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

fetch() {
  curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors "$1" -o "$2"
}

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
  fetch "https://cairographics.org/releases/pixman-0.43.4.tar.gz" pixman.tar.gz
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
  fetch "https://github.com/PCRE2Project/pcre2/releases/download/pcre2-10.44/pcre2-10.44.tar.gz" pcre2.tar.gz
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
  fetch "https://github.com/libffi/libffi/releases/download/v3.4.8/libffi-3.4.8.tar.gz" libffi.tar.gz
  tar -xf libffi.tar.gz
  (
    cd libffi-3.4.8
    CC="${CC}" CFLAGS="${COMMON_FLAGS}" ./configure --host=aarch64-apple-darwin --prefix="${PREFIX}" --disable-shared --enable-static
    make -j"$(sysctl -n hw.ncpu)" install
  )

  # 4. glib (patch gnulib frexp/frexpl cross-compile check for iOS)
  fetch "https://download.gnome.org/sources/glib/2.82/glib-2.82.2.tar.xz" glib.tar.xz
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
  fetch "https://gitlab.freedesktop.org/slirp/libslirp/-/archive/v4.8.0/libslirp-v4.8.0.tar.gz" libslirp.tar.gz
  tar -xf libslirp.tar.gz
  meson setup slirp-build libslirp-v4.8.0 \
    --cross-file ios-cross.txt \
    --prefix="${PREFIX}" \
    --default-library=static
  ninja -C slirp-build install

  touch "${PREFIX}/.deps-done"
fi

if [ "${MODE}" != "--deps-only" ] && {
  [ ! -f "${OUT_DIR}/libqemu-aarch64.dylib" ] ||
  [ ! -f "${OUT_DIR}/libqemu-x86_64.dylib" ] ||
  [ ! -f "${OUT_DIR}/libqemu-aarch64-tci.dylib" ] ||
  [ ! -f "${OUT_DIR}/libqemu-x86_64-tci.dylib" ] ||
  [ ! -f "${OUT_DIR}/pc-bios/bios-256k.bin" ];
}; then
  echo "=== Building QEMU ${QEMU_VER} iOS shared libraries (JIT + TCI) ==="
  cd "$WORK_DIR"
  if [ ! -d "qemu-${QEMU_VER}" ]; then
    fetch "https://download.qemu.org/qemu-${QEMU_VER}.tar.xz" "qemu-${QEMU_VER}.tar.xz"
    tar -xf "qemu-${QEMU_VER}.tar.xz"
  fi

  MAC_SDK="$(xcrun --sdk macosx --show-sdk-path)"
  MAC_CC="$(xcrun --sdk macosx -f clang)"
  MAC_CXX="$(xcrun --sdk macosx -f clang++)"
  mkdir -p "${WORK_DIR}/bin"

  cat > "${WORK_DIR}/bin/mac-clang" <<EOF
#!/usr/bin/env bash
exec "${MAC_CC}" -isysroot "${MAC_SDK}" "\$@"
EOF
  cat > "${WORK_DIR}/bin/mac-clang++" <<EOF
#!/usr/bin/env bash
exec "${MAC_CXX}" -isysroot "${MAC_SDK}" "\$@"
EOF
  chmod +x "${WORK_DIR}/bin/mac-clang" "${WORK_DIR}/bin/mac-clang++"

  cat > "${WORK_DIR}/macos-native.txt" <<EOF
[binaries]
c = '${WORK_DIR}/bin/mac-clang'
cpp = '${WORK_DIR}/bin/mac-clang++'
ar = '$(xcrun --sdk macosx -f ar)'
strip = '$(xcrun --sdk macosx -f strip)'
EOF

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

  export CC_FOR_BUILD="${WORK_DIR}/bin/mac-clang"
  export CXX_FOR_BUILD="${WORK_DIR}/bin/mac-clang++"

  cat > "${WORK_DIR}/ios_compat.h" <<'EOF'
#ifndef QEMU_IOS_COMPAT_H
#define QEMU_IOS_COMPAT_H
#if defined(__APPLE__) && !defined(__cplusplus)
#include <TargetConditionals.h>
#if TARGET_OS_IPHONE
#include <unistd.h>
#include <stdlib.h>
#include <spawn.h>
#include <pthread.h>
#include <stdint.h>
#include <string.h>
#include <sys/mount.h>
#ifdef FSCALE
#undef FSCALE
#endif
#define fork() (-1)
#define vfork() (-1)
#define posix_spawn(p, path, fa, attr, argv, envp) (-1)
#define posix_spawnp(p, file, fa, attr, argv, envp) (-1)
#define pthread_jit_write_protect_np(enabled) ((void)(enabled))
static inline char *qemu_ios_strchrnul(const char *s, int c) {
    char *p = strchr(s, c);
    return p ? p : (char *)(uintptr_t)(s + strlen(s));
}
#define strchrnul qemu_ios_strchrnul
#endif
#endif
#endif
EOF

  # Patch QEMU configure to pass macos-native.txt directly to pyvenv meson, and skip unused hexagon target
  python3 - "${WORK_DIR}/macos-native.txt" "${WORK_DIR}/qemu-${QEMU_VER}" <<'PYEOF'
import re, sys
native_file, qdir = sys.argv[1], sys.argv[2]

cfg_path = f"{qdir}/configure"
cfg = open(cfg_path).read()
if native_file not in cfg:
    cfg = re.sub(
        r'(["\']?\$\{?meson\}?["\']?\s+setup\b)',
        rf'\1 --native-file="{native_file}"',
        cfg,
    )
    open(cfg_path, "w").write(cfg)

tmeson_path = f"{qdir}/target/meson.build"
tm = open(tmeson_path).read()
tm = tm.replace("subdir('hexagon')", "# skipped hexagon")
open(tmeson_path, "w").write(tm)
PYEOF

  build_qemu_variant() {
    local SUFFIX="$1"
    local EXTRA_TCG="$2"
    local BDIR="${WORK_DIR}/qemu-build${SUFFIX}"

    if [ -f "${OUT_DIR}/libqemu-aarch64${SUFFIX}.dylib" ] && [ -f "${OUT_DIR}/libqemu-x86_64${SUFFIX}.dylib" ]; then
      return 0
    fi

    echo "=== Configuring QEMU ${QEMU_VER} variant '${SUFFIX:-jit}' ==="
    rm -rf "$BDIR" && mkdir -p "$BDIR"
    cd "$BDIR"

    "../qemu-${QEMU_VER}/configure" \
      --cross-prefix="" \
      --host-cc="${WORK_DIR}/bin/mac-clang" \
      --cc="${CC}" \
      --cxx="${CXX}" \
      --extra-cflags="${COMMON_FLAGS} -I${PREFIX}/include -include ${WORK_DIR}/ios_compat.h -Wno-error" \
      --extra-ldflags="${COMMON_FLAGS} -L${PREFIX}/lib" \
      --target-list=aarch64-softmmu,x86_64-softmmu \
      --enable-tcg \
      ${EXTRA_TCG} \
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
      python3 - "${ARCH}" "${SUFFIX}" "${CC}" "${STRIP}" "${COMMON_FLAGS}" "${PREFIX}" "${OUT_DIR}" <<'PYEOF'
import re, shlex, subprocess, sys
arch, suffix, cc, strip_bin, cflags, prefix, out_dir = sys.argv[1:8]
ninja = open("build.ninja").read()
m = re.search(rf"(?m)^build qemu-system-{arch}-unsigned:[^\n]*(?:\n [^\n]*)*", ninja)
if not m:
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
if not inputs:
    raise RuntimeError(f"No object/archive inputs parsed for qemu-system-{arch} from: {header[:200]}")

link_args = []
la_m = re.search(r"^\s*LINK_ARGS\s*=\s*(.+)$", block, re.M)
if la_m:
    toks = shlex.split(la_m.group(1))
    i = 0
    while i < len(toks):
        tok = toks[i]
        if tok in ("-pie", "-Wl,-pie"):
            i += 1
            continue
        if tok.startswith("-Wl,-exported_symbols"):
            if "," not in tok.removeprefix("-Wl,") and i + 1 < len(toks):
                i += 2
            else:
                i += 1
            continue
        if tok in ("-include", "-o") and i + 1 < len(toks):
            i += 2
            continue
        if tok in ("-framework", "-weak_framework", "-arch", "-isysroot", "-L", "-l") and i + 1 < len(toks):
            link_args.extend([tok, toks[i + 1]])
            i += 2
            continue
        if tok.startswith("-") or tok.endswith(".a") or tok.endswith(".tbd"):
            link_args.append(tok)
        i += 1

dylib_name = f"libqemu-{arch}{suffix}.dylib"
out_dylib = f"{out_dir}/{dylib_name}"
cmd = (
    [cc] + cflags.split()
    + [
        "-dynamiclib",
        "-install_name", f"@rpath/{dylib_name}",
        "-Wl,-u,_qemu_init", "-Wl,-u,_qemu_main_loop", "-Wl,-u,_qemu_cleanup",
        "-o", out_dylib,
    ]
    + inputs
    + link_args
    + [f"-L{prefix}/lib", "-lglib-2.0", "-lgobject-2.0", "-lpixman-1", "-lslirp", "-lffi", "-lpcre2-8", "-lz", "-liconv", "-lresolv", "-lm", "-framework", "Foundation", "-framework", "CoreFoundation"]
)
print("Linking", dylib_name, "inputs=", len(inputs))
subprocess.check_call(cmd)
subprocess.check_call([strip_bin, "-x", out_dylib])

exports = subprocess.check_output(["nm", "-gU", out_dylib], text=True)
for sym in ("_qemu_init", "_qemu_main_loop", "_qemu_cleanup"):
    if sym not in exports:
        raise RuntimeError(f"Missing exported symbol {sym} in {out_dylib}")
PYEOF
    done

    cd "$WORK_DIR"
    rm -rf "$BDIR"
  }

  build_qemu_variant "" ""
  build_qemu_variant "-tci" "--enable-tcg-interpreter"

  mkdir -p "${OUT_DIR}/pc-bios"
  for f in bios.bin bios-256k.bin bios-microvm.bin linuxboot.bin linuxboot_dma.bin \
           kvmvapic.bin pvh.bin vgabios.bin vgabios-stdvga.bin vgabios-virtio.bin \
           efi-e1000.rom efi-e1000e.rom efi-virtio.rom qboot.rom; do
    if [ -f "${WORK_DIR}/qemu-${QEMU_VER}/pc-bios/${f}" ]; then
      cp "${WORK_DIR}/qemu-${QEMU_VER}/pc-bios/${f}" "${OUT_DIR}/pc-bios/"
    fi
  done
fi

echo "Done: ${OUT_DIR}"
