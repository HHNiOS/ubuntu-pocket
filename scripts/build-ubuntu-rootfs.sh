#!/usr/bin/env bash
set -euo pipefail

# Build minimal bootable Ubuntu 24.04 LTS images (arm64 + x86_64) for UbuntuPocket.
# Runs on Ubuntu 24.04 x86_64 (uses qemu-user-static/binfmt or native apt download).

OUT_DIR="${1:-$(pwd)/dist/images}"
mkdir -p "$OUT_DIR"

UBUNTU_BASE_VER="24.04"
BASE_URL="https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release"

setup_arm64_apt() {
  if [ ! -f /etc/apt/sources.list.d/arm64-ports.list ]; then
    sudo dpkg --add-architecture arm64
    sudo tee /etc/apt/sources.list.d/arm64-ports.list >/dev/null <<'EOF'
deb [arch=arm64] http://ports.ubuntu.com/ubuntu-ports noble main universe
deb [arch=arm64] http://ports.ubuntu.com/ubuntu-ports noble-updates main universe
EOF
    if [ -f /etc/apt/sources.list.d/ubuntu.sources ]; then
      sudo sed -i 's/^Architectures:.*/Architectures: amd64/' /etc/apt/sources.list.d/ubuntu.sources || true
    fi
    sudo apt-get update -o Acquire::Languages=none || true
  fi
}

build_arch() {
  local ARCH="$1"       # arm64 | x86_64
  local DEB_ARCH="$2"   # arm64 | amd64
  local CONSOLE="$3"    # ttyAMA0 | ttyS0
  local IMG_SIZE_MB="${4:-1536}"

  local WORK="/tmp/ubuntupocket-${ARCH}"
  local ROOT="$WORK/rootfs"
  rm -rf "$WORK"
  mkdir -p "$ROOT"

  local TARBALL
  TARBALL=$(curl -fsSL "${BASE_URL}/" | grep -oE "ubuntu-base-24\.04(\.[0-9]+)?-base-${DEB_ARCH}\.tar\.gz" | sort -V | tail -n1)
  if [ -z "$TARBALL" ]; then
    echo "Failed to resolve latest ubuntu-base tarball for ${DEB_ARCH}" >&2
    exit 1
  fi
  echo "Downloading ${TARBALL}..."
  curl -fsSL "${BASE_URL}/${TARBALL}" -o "$WORK/${TARBALL}"
  sudo tar -xzf "$WORK/${TARBALL}" -C "$ROOT"

  # Minimal /sbin/init + network + 9p shared mount + root autologin on serial console
  sudo tee "$ROOT/sbin/pocket-init" >/dev/null <<EOF
#!/bin/sh
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mkdir -p /dev/pts /dev/shm /mnt/ios /run /tmp
mount -t devpts devpts /dev/pts
mount -t tmpfs tmpfs /run
mount -t tmpfs tmpfs /tmp
hostname ubuntu-pocket
ip link set lo up 2>/dev/null || ifconfig lo up 2>/dev/null || true
ip link set eth0 up 2>/dev/null || true
udhcpc -i eth0 -n -q 2>/dev/null || dhclient eth0 2>/dev/null || true
mount -t 9p -o trans=virtio,version=9p2000.L ios_shared /mnt/ios 2>/dev/null || true
echo "Ubuntu 24.04 (${ARCH}) ready. Shared iOS folder: /mnt/ios"
while true; do
  setsid sh -c "exec /bin/bash -l </dev/${CONSOLE} >/dev/${CONSOLE} 2>&1"
done
EOF
  sudo chmod +x "$ROOT/sbin/pocket-init"
  sudo ln -sf /sbin/pocket-init "$ROOT/sbin/init"

  # Create ext4 disk image
  local IMG="$OUT_DIR/ubuntu-${ARCH}.img"
  truncate -s "${IMG_SIZE_MB}M" "$IMG"
  sudo mke2fs -t ext4 -d "$ROOT" -F "$IMG"

  # Fetch matching Ubuntu generic/virtual kernel + modules
  local K_TMP="$WORK/kernel"
  mkdir -p "$K_TMP/extracted"
  (
    cd "$K_TMP"
    if [ "$DEB_ARCH" = "arm64" ]; then
      setup_arm64_apt
      apt-get download linux-image-virtual:arm64 || true
      local KPKG
      KPKG=$(apt-cache depends linux-image-virtual:arm64 2>/dev/null | awk '/Depends: linux-image-[0-9]/{print $2; exit}')
      if [ -n "$KPKG" ]; then
        apt-get download "${KPKG}:arm64" || true
      fi
    else
      apt-get download linux-image-virtual || true
      local KPKG
      KPKG=$(apt-cache depends linux-image-virtual 2>/dev/null | awk '/Depends: linux-image-[0-9]/{print $2; exit}')
      if [ -n "$KPKG" ]; then
        apt-get download "${KPKG}" || true
      fi
    fi
    for deb in *.deb; do
      [ -f "$deb" ] && dpkg-deb -x "$deb" "$K_TMP/extracted"
    done
  )

  local VMLINUZ
  VMLINUZ=$(find "$K_TMP/extracted/boot" -name "vmlinuz-*" 2>/dev/null | head -n1 || true)
  if [ -n "$VMLINUZ" ]; then
    cp "$VMLINUZ" "$OUT_DIR/vmlinuz-${ARCH}"
  fi

  local INITRD
  INITRD=$(find "$K_TMP/extracted/boot" -name "initrd.img-*" 2>/dev/null | head -n1 || true)
  if [ -n "$INITRD" ]; then
    cp "$INITRD" "$OUT_DIR/initrd-${ARCH}"
  fi

  sudo rm -rf "$WORK"
  echo "Built $ARCH -> $OUT_DIR"
}

build_arch "arm64" "arm64" "ttyAMA0" 1536
build_arch "x86_64" "amd64" "ttyS0" 1536
