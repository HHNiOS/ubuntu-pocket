# UbuntuPocket

iOS app (SwiftUI + SwiftTerm + QEMU bridge) chạy **Ubuntu 24.04 LTS** với cả **ARM64** và **x86_64**, build ra `.ipa` qua GitHub Actions.

## Cấu trúc
- `project.yml` — cấu hình XcodeGen (kéo `SwiftTerm` qua SPM)
- `Sources/QemuBridge/` — C bridge kiểm tra JIT (`csops` `CS_DEBUGGED`), tạo `socketpair` cho serial console, và `dlopen` `libqemu-aarch64.dylib` / `libqemu-x86_64.dylib`
- `Sources/App/` — SwiftUI + `SwiftTerm` terminal + `AVAudioSession` keep-alive + chia sẻ thư mục `Documents/shared` (`/mnt/ios`)
- `scripts/build-ubuntu-rootfs.sh` — đóng gói `ubuntu-base-24.04` (ARM64 + x86_64) thành `ubuntu-*.img` + `vmlinuz-*` + `initrd-*`
- `scripts/build-qemu-ios.sh` — cross-compile QEMU iOS arm64 dylibs
- `.github/workflows/build-ipa.yml` — GitHub Actions build `UbuntuPocket-unsigned.ipa` + `ubuntu-24.04-images`

## Dùng trên iPhone/iPad
1. Push thư mục `ubuntu-pocket` lên GitHub repo → chạy Actions **Build UbuntuPocket IPA**.
2. Tải 2 artifact: `UbuntuPocket-IPA` và `ubuntu-24.04-images`.
3. Sideload `UbuntuPocket-unsigned.ipa` qua SideStore / AltStore (bật JIT qua StikDebug/SideStore để chạy nhanh).
4. Mở app **Tệp (Files)** → `On My iPhone/iPad` → `UbuntuPocket` → `images/` và thả `vmlinuz-arm64`, `initrd-arm64`, `ubuntu-arm64.img` (hoặc bản `x86_64`) vào → bấm **Boot**.
