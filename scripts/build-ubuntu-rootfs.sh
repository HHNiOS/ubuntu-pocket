#!/usr/bin/env bash
set -euo pipefail

# Build minimal bootable Ubuntu 24.04 LTS images (arm64 + x86_64) for UbuntuPocket.
# Runs on Ubuntu 24.04 x86_64 (uses qemu-user-static/binfmt or native apt download).

OUT_DIR="${1:-$(pwd)/dist/images}"
mkdir -p "$OUT_DIR"

UBUNTU_BASE_VER="24.04.1"
BASE_URL="https://cdimage.ubuntu.com/ubuntu-base/releases/24.04/release"

build_arch() {
  local ARCH="$1"       # arm64 | x86_64
  local DEB_ARCH="$2"   # arm64 | amd64
  local CONSOLE="$3"    # ttyAMA0 | ttyS0
  local IMG_SIZE_MB="${4:-1536}"

  local WORK="/tmp/ubuntupocket-${ARCH}"
  local ROOT="$WORK/rootfs"
  rm -rf "$WORK"
  mkdir -p "$ROOT"

  local TARBALL="ubuntu-base-${UBUNTU_BASE_VER}-base-${DEB_ARCH}.tar.gz"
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

  # Fetch matching Ubuntu generic/virtual kernel + initrd
  local K_TMP="$WORK/kernel"
  mkdir -p "$K_TMP"
  (
    cd "$K_TMP"
    if [ "$DEB_ARCH" = "arm64" ]; then
      apt-get download -o APT::Architecture=arm64 linux-image-virtual:arm64 || true
    else
      apt-get download linux-image-virtual || true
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
