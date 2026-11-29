#!/usr/bin/env bash
set -euo pipefail

# Cross-compile QEMU softmmu (aarch64 + x86_64) as iOS arm64 dylibs on macOS.
# Requires: Xcode, meson, ninja, pkg-config, cmake, python3.

MODE="${1:-all}" # all | --deps-only | --qemu-only
QEMU_VER="9.1.2"
ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
WORK_DIR="${ROOT_DIR}/.build-qemu"
PREFIX="${WORK_DIR}/sysroot-ios-arm64"
OUT_DIR="${ROOT_DIR}/Build/Frameworks"

mkdir -p "$WORK_DIR" "$PREFIX" "$OUT_DIR"

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path)"
CC="$(xcrun --sdk iphoneos -f clang)"
CXX="$(xcrun --sdk iphoneos -f clang++)"
AR="$(xcrun --sdk iphoneos -f ar)"
RANLIB="$(xcrun --sdk iphoneos -f ranlib)"
STRIP="$(xcrun --sdk iphoneos -f strip)"

COMMON_FLAGS="-arch arm64 -isysroot ${SDK_PATH} -miphoneos-version-min=16.0 -O2"
export PKG_CONFIG_PATH="${PREFIX}/lib/pkgconfig"
export PKG_CONFIG_LIBDIR="${PREFIX}/lib/pkgconfig"

if [ "${MODE}" != "--qemu-only" ] && [ ! -f "${PREFIX}/.deps-done" ]; then
  echo "=== Building iOS arm64 dependencies (pixman, libslirp, glib) ==="
  cd "$WORK_DIR"

  # 1. pixman
  curl -fsSL "https://cairographics.org/releases/pixman-0.43.4.tar.gz" -o pixman.tar.gz
  tar -xf pixman.tar.gz
  cat > ios-cross.txt <<EOF
[binaries]
c = '${CC}'
cpp = '${CXX}'
ar = '${AR}'
strip = '${STRIP}'
pkgconfig = 'pkg-config'

[built-in options]
c_args = ['-arch', 'arm64', '-isysroot', '${SDK_PATH}', '-miphoneos-version-min=16.0', '-O2']
cpp_args = ['-arch', 'arm64', '-isysroot', '${SDK_PATH}', '-miphoneos-version-min=16.0', '-O2']
c_link_args = ['-arch', 'arm64', '-isysroot', '${SDK_PATH}', '-miphoneos-version-min=16.0']
cpp_link_args = ['-arch', 'arm64', '-isysroot', '${SDK_PATH}', '-miphoneos-version-min=16.0']

[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'arm64'
endian = 'little'

[properties]
needs_exe_wrapper = true
growing_stack = false
have_c99_vsnprintf = true
have_c99_snprintf = true
have_unix98_printf = true
EOF

  meson setup pixman-build pixman-0.43.4 \
    --cross-file ios-cross.txt \
    --prefix="${PREFIX}" \
    --default-library=static \
    -Dtests=disabled -Ddemos=disabled
  ninja -C pixman-build install

  # 2. libpcre2
  curl -fsSL "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-10.44/pcre2-10.44.tar.gz" -o pcre2.tar.gz
  tar -xf pcre2.tar.gz
  meson setup pcre2-build pcre2-10.44 \
    --cross-file ios-cross.txt \
    --prefix="${PREFIX}" \
    --default-library=static || (
      cd pcre2-10.44
      CC="${CC}" CFLAGS="${COMMON_FLAGS}" ./configure --host=aarch64-apple-darwin --prefix="${PREFIX}" --disable-shared --enable-static
      make -j"$(sysctl -n hw.ncpu)" install
    )

  # 3. libffi (>= 3.4.8 fixes Xcode 16 aarch64 sysv.S CFI error)
  curl -fsSL "https://github.com/libffi/libffi/releases/download/v3.4.8/libffi-3.4.8.tar.gz" -o libffi.tar.gz
  tar -xf libffi.tar.gz
  (
    cd libffi-3.4.8
    CC="${CC}" CFLAGS="${COMMON_FLAGS}" ./configure --host=aarch64-apple-darwin --prefix="${PREFIX}" --disable-shared --enable-static
    make -j"$(sysctl -n hw.ncpu)" install
  )

  # 4. glib (patch gnulib frexp/frexpl cross-compile check for iOS)
  curl -fsSL "https://download.gnome.org/sources/glib/2.82/glib-2.82.2.tar.xz" -o glib.tar.xz
  tar -xf glib.tar.xz
  python3 -c "
p = 'glib-2.82.2/glib/gnulib/meson.build'
s = open(p).read()
s = s.replace(\"error('frexpl() is missing or broken beyond repair, and we have nothing to replace it with')\", \"gl_cv_func_frexpl_works = true\")
s = s.replace(\"error('frexp() is missing or broken beyond repair, and we have nothing to replace it with')\", \"gl_cv_func_frexp_works = true\")
open(p, 'w').write(s)
"
  rm -rf glib-build
  meson setup glib-build glib-2.82.2 \
    --cross-file ios-cross.txt \
    --prefix="${PREFIX}" \
    --default-library=static \
    -Dtests=false -Dglib_debug=disabled -Dnls=disabled
  ninja -C glib-build install

  # 5. libslirp
  curl -fsSL "https://gitlab.freedesktop.org/slirp/libslirp/-/archive/v4.8.0/libslirp-v4.8.0.tar.gz" -o libslirp.tar.gz
  tar -xf libslirp.tar.gz
  meson setup slirp-build libslirp-v4.8.0 \
    --cross-file ios-cross.txt \
    --prefix="${PREFIX}" \
    --default-library=static
  ninja -C slirp-build install

  touch "${PREFIX}/.deps-done"
fi

if [ "${MODE}" != "--deps-only" ] && { [ ! -f "${OUT_DIR}/libqemu-aarch64.dylib" ] || [ ! -f "${OUT_DIR}/libqemu-x86_64.dylib" ]; }; then
  echo "=== Building QEMU ${QEMU_VER} iOS shared libraries ==="
  cd "$WORK_DIR"
  if [ ! -d "qemu-${QEMU_VER}" ]; then
    curl -fsSL "https://download.qemu.org/qemu-${QEMU_VER}.tar.xz" -o "qemu-${QEMU_VER}.tar.xz"
    tar -xf "qemu-${QEMU_VER}.tar.xz"
  fi

  rm -rf qemu-build && mkdir -p qemu-build
  cd qemu-build
  MAC_SDK="$(xcrun --sdk macosx --show-sdk-path)"
  MAC_CC="$(xcrun --sdk macosx -f clang)"
  MAC_CXX="$(xcrun --sdk macosx -f clang++)"
  cat > "${WORK_DIR}/macos-native.txt" <<EOF
[binaries]
c = ['${MAC_CC}', '-isysroot', '${MAC_SDK}']
cpp = ['${MAC_CXX}', '-isysroot', '${MAC_SDK}']
ar = '$(xcrun --sdk macosx -f ar)'
strip = '$(xcrun --sdk macosx -f strip)'
EOF
  mkdir -p "${WORK_DIR}/bin"
  REAL_MESON="$(command -v meson)"
  cat > "${WORK_DIR}/bin/meson" <<EOF
#!/usr/bin/env bash
if [ "\${1:-}" = "setup" ]; then
  shift
  exec "${REAL_MESON}" setup "\$@" --native-file="${WORK_DIR}/macos-native.txt"
fi
exec "${REAL_MESON}" "\$@"
EOF
  chmod +x "${WORK_DIR}/bin/meson"
  export PATH="${WORK_DIR}/bin:${PATH}"
  export MESON="${WORK_DIR}/bin/meson"

  export CC_FOR_BUILD="$(xcrun --sdk macosx -f clang)"
  export CXX_FOR_BUILD="$(xcrun --sdk macosx -f clang++)"
  # Patch QEMU configure to pass macos-native.txt directly to pyvenv meson, and skip unused hexagon target
  python3 - "${WORK_DIR}/macos-native.txt" "../qemu-${QEMU_VER}" <<'PYEOF'
import sys
native_file, qdir = sys.argv[1], sys.argv[2]

cfg_path = f"{qdir}/configure"
cfg = open(cfg_path).read()
if native_file not in cfg:
    cfg = cfg.replace('"$meson" setup', f'"$meson" setup --native-file="{native_file}"')
    cfg = cfg.replace('${meson} setup', f'${{meson}} setup --native-file="{native_file}"')
    open(cfg_path, "w").write(cfg)

tmeson_path = f"{qdir}/target/meson.build"
tm = open(tmeson_path).read()
tm = tm.replace("subdir('hexagon')", "# skipped hexagon")
open(tmeson_path, "w").write(tm)
PYEOF

  "../qemu-${QEMU_VER}/configure" \
    --cross-prefix="" \
    --host-cc="${MAC_CC}" \
    --cc="${CC}" \
    --cxx="${CXX}" \
    --extra-cflags="${COMMON_FLAGS} -I${PREFIX}/include -Wno-error" \
    --extra-ldflags="${COMMON_FLAGS} -L${PREFIX}/lib" \
    --target-list=aarch64-softmmu,x86_64-softmmu \
    --enable-tcg \
    --enable-pixman \
    --enable-slirp \
    --disable-cocoa \
    --disable-sdl \
    --disable-gtk \
    --disable-vnc \
    --disable-curses \
    --disable-docs \
    --disable-tools \
    --disable-werror \
    --without-default-features \
    --enable-virtfs

  ninja -j"$(sysctl -n hw.ncpu)" qemu-system-aarch64 qemu-system-x86_64

  for ARCH in aarch64 x86_64; do
    # Link target as real iOS MH_DYLIB exporting qemu_init / qemu_main_loop / qemu_cleanup
    python3 - "${ARCH}" "${CC}" "${COMMON_FLAGS}" "${PREFIX}" "${OUT_DIR}" <<'PYEOF'
import re, shlex, subprocess, sys
arch, cc, cflags, prefix, out_dir = sys.argv[1:6]
ninja = open("build.ninja").read()
m = re.search(rf"(?m)^build qemu-system-{arch}:[^\n]*(?:\n [^\n]*)*", ninja)
if not m:
    raise RuntimeError(f"Could not find build rule for qemu-system-{arch}")
block = m.group(0).replace("$\n", " ")
header = block.split("\n")[0].split(":", 1)[1]
# Strip rule name + implicit/order-only deps after '|'
parts = header.split("|")[0].split()
if parts:
    parts = parts[1:]  # drop ninja rule name (e.g. c_LINKER)
inputs = [tok for tok in parts if (tok.endswith(".o") or tok.endswith(".a") or tok.endswith(".fa")) and "system_main" not in tok]

link_args = []
la_m = re.search(r"^\s*LINK_ARGS\s*=\s*(.+)$", block, re.M)
if la_m:
    for tok in shlex.split(la_m.group(1)):
        if tok in ("-pie", "-Wl,-pie") or tok.startswith("-Wl,-exported_symbols"):
            continue
        if tok.startswith("-") or tok.endswith(".a") or tok.endswith(".tbd"):
            link_args.append(tok)

cmd = (
    [cc] + cflags.split()
    + ["-dynamiclib", "-install_name", f"@rpath/libqemu-{arch}.dylib", "-o", f"{out_dir}/libqemu-{arch}.dylib"]
    + inputs
    + link_args
    + [f"-L{prefix}/lib", "-lglib-2.0", "-lgobject-2.0", "-lpixman-1", "-lslirp", "-lffi", "-lpcre2-8", "-lintl", "-lz", "-liconv", "-lresolv", "-lm", "-framework", "Foundation", "-framework", "CoreFoundation"]
)
print("Linking", f"libqemu-{arch}.dylib", "inputs=", len(inputs))
subprocess.check_call(cmd)
PYEOF
  done
fi

echo "Done: ${OUT_DIR}"
