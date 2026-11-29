#!/usr/bin/env bash
set -euo pipefail

# Build minimal bootable Ubuntu 24.04 LTS images (arm64 + x86_64) for UbuntuPocket.
# Outputs compressed rootfs images (.img.gz), vmlinuz-*, and initrd-* (when virtio is modular).

OUT_DIR="${1:-$(pwd)/dist/images}"
mkdir -p "$OUT_DIR"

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

build_initrd() {
  local DEB_ARCH="$1"
  local K_EXTRACTED="$2"
  local OUT_INITRD="$3"
  local WORK_INIT="$4"

  rm -rf "$WORK_INIT"
  mkdir -p "$WORK_INIT/root/bin" "$WORK_INIT/root/lib/modules" "$WORK_INIT/root/newroot" "$WORK_INIT/root/dev" "$WORK_INIT/root/proc" "$WORK_INIT/root/sys" "$WORK_INIT/bb"

  (
    cd "$WORK_INIT/bb"
    apt-get download "busybox-static:${DEB_ARCH}"
    dpkg-deb -x ./*.deb "$WORK_INIT/bb/extracted"
  )
  cp "$WORK_INIT/bb/extracted/bin/busybox" "$WORK_INIT/root/bin/busybox"
  chmod +x "$WORK_INIT/root/bin/busybox"
  for cmd in sh mount umount switch_root insmod mkdir sleep mknod; do
    ln -sf /bin/busybox "$WORK_INIT/root/bin/$cmd"
  done

  # Collect virtio & 9p modules (decompressing .ko.zst so busybox insmod can load them)
  local MOD_ORDER=""
  for mod in \
    virtio.ko virtio_ring.ko virtio_pci_modern_dev.ko virtio_pci_legacy_dev.ko virtio_pci.ko \
    virtio_blk.ko netfs.ko 9pnet.ko 9pnet_virtio.ko 9p.ko; do
    local FOUND
    FOUND=$(find "$K_EXTRACTED/lib/modules" -name "${mod}*" 2>/dev/null | head -n1 || true)
    if [ -n "$FOUND" ]; then
      local DEST="$WORK_INIT/root/lib/modules/${mod}"
      if [[ "$FOUND" == *.zst ]]; then
        zstd -dc "$FOUND" > "$DEST"
      elif [[ "$FOUND" == *.xz ]]; then
        xz -dc "$FOUND" > "$DEST"
      else
        cp "$FOUND" "$DEST"
      fi
      MOD_ORDER="${MOD_ORDER} /lib/modules/${mod}"
    fi
  done

  cat > "$WORK_INIT/root/init" <<EOF
#!/bin/sh
export PATH=/bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null || true
for m in ${MOD_ORDER}; do
  [ -f "\$m" ] && insmod "\$m" 2>/dev/null || true
done
i=0
while [ ! -b /dev/vda ] && [ "\$i" -lt 30 ]; do
  sleep 1
  i=\$((i + 1))
done
mount -t ext4 -o rw /dev/vda /newroot || exec /bin/sh
exec switch_root /newroot /sbin/init
EOF
  chmod +x "$WORK_INIT/root/init"

  (
    cd "$WORK_INIT/root"
    find . -print0 | cpio --null -ov --format=newc 2>/dev/null | gzip -9 > "$OUT_INITRD"
  )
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

  if [ "$DEB_ARCH" = "arm64" ]; then
    setup_arm64_apt
  fi

  local TARBALL
  TARBALL=$(curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors "${BASE_URL}/" | grep -oE "ubuntu-base-24\.04(\.[0-9]+)?-base-${DEB_ARCH}\.tar\.gz" | sort -V | tail -n1)
  if [ -z "$TARBALL" ]; then
    echo "Failed to resolve latest ubuntu-base tarball for ${DEB_ARCH}" >&2
    exit 1
  fi
  echo "Downloading ${TARBALL}..."
  curl -fsSL --retry 5 --retry-delay 5 --retry-all-errors "${BASE_URL}/${TARBALL}" -o "$WORK/${TARBALL}"
  sudo tar -xzf "$WORK/${TARBALL}" -C "$ROOT"

  # Fetch matching Ubuntu generic/virtual kernel + modules
  local K_TMP="$WORK/kernel"
  mkdir -p "$K_TMP/extracted"
  (
    cd "$K_TMP"
    apt-get download "linux-image-virtual:${DEB_ARCH}" || true
    local DEPS
    DEPS=$(apt-cache depends --recurse --no-recommends --no-suggests --no-conflicts --no-breaks --no-replaces --no-enhances "linux-image-virtual:${DEB_ARCH}" 2>/dev/null \
      | awk '/Depends: (linux-image-|linux-modules-)/{gsub(/:.*/, "", $2); print $2}' | sort -u)
    for pkg in $DEPS; do
      apt-get download "${pkg}:${DEB_ARCH}" || apt-get download "${pkg}" || true
    done
    for deb in *.deb; do
      [ -f "$deb" ] && dpkg-deb -x "$deb" "$K_TMP/extracted"
    done
  )

  if [ -d "$K_TMP/extracted/lib/modules" ]; then
    sudo mkdir -p "$ROOT/lib/modules"
    sudo cp -a "$K_TMP/extracted/lib/modules/." "$ROOT/lib/modules/"
  fi

  # Minimal /sbin/init + network + 9p shared mount + root autologin on serial console
  sudo tee "$ROOT/sbin/pocket-init" >/dev/null <<EOF
#!/bin/sh
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev 2>/dev/null || true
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

  # Create ext4 disk image and compress to .img.gz for IPA bundling
  local IMG="$WORK/ubuntu-${ARCH}.img"
  truncate -s "${IMG_SIZE_MB}M" "$IMG"
  sudo mke2fs -t ext4 -d "$ROOT" -F "$IMG"
  gzip -9 -c "$IMG" > "$OUT_DIR/ubuntu-${ARCH}.img.gz"

  local VMLINUZ
  VMLINUZ=$(find "$K_TMP/extracted/boot" -name "vmlinuz-*" 2>/dev/null | head -n1 || true)
  if [ -z "$VMLINUZ" ]; then
    echo "Failed to find vmlinuz for ${ARCH}" >&2
    exit 1
  fi
  cp "$VMLINUZ" "$OUT_DIR/vmlinuz-${ARCH}"

  local INITRD
  INITRD=$(find "$K_TMP/extracted/boot" -name "initrd.img-*" 2>/dev/null | head -n1 || true)
  if [ -n "$INITRD" ]; then
    cp "$INITRD" "$OUT_DIR/initrd-${ARCH}"
  elif ! grep -qs "^CONFIG_VIRTIO_BLK=y" "$K_TMP/extracted/boot/config-"* 2>/dev/null; then
    build_initrd "$DEB_ARCH" "$K_TMP/extracted" "$OUT_DIR/initrd-${ARCH}" "$WORK/initrd-build"
  fi

  sudo rm -rf "$WORK"
  echo "Built $ARCH -> $OUT_DIR"
}

build_arch "arm64" "arm64" "ttyAMA0" 1536
build_arch "x86_64" "amd64" "ttyS0" 1536
