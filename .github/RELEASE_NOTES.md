Aeris is a native, offline viewer for phone authenticator exports. Your phone remains the source of truth.

## Downloads

| Your system | Download |
| --- | --- |
| Windows x64 | `aeris_windows_amd64-setup.exe` (installer) · `aeris_windows_amd64.zip` (portable) |
| Windows ARM64 | `aeris_windows_arm64-setup.exe` (installer) · `aeris_windows_arm64.zip` (portable) |
| macOS 13 or newer (Intel and Apple silicon) | `aeris_macos_universal.dmg` |
| Linux x86-64 · Ubuntu 24.04 or compatible newer systems | `aeris_linux_amd64.AppImage` |
| Linux ARM64 · Ubuntu 24.04 or compatible newer systems | `aeris_linux_arm64.AppImage` |
| Artix / Arch Linux x86-64 | `aeris-1.0.3-1-x86_64.pkg.tar.zst` |

Windows and Mac packages have no publisher signature; the Mac app is not notarized.

## Changes since v0.1.0

- The Artix/Arch package no longer pins an exact `zxing-cpp` version, so system upgrades to zxing-cpp 3.2.0 are no longer blocked. It requires `zxing-cpp` at or above its build version; protobuf and Abseil remain pinned to their build versions.
- Windows ARM64, Linux ARM64 and universal macOS packages.

## Installation

- **Windows:** run the installer, or extract the portable ZIP and open `bin/aeris.exe`.
- **Mac:** open the DMG and drag Aeris to Applications.
- **Linux AppImage:** `chmod +x aeris_linux_*.AppImage`, then launch it. Without FUSE, use `APPIMAGE_EXTRACT_AND_RUN=1`. A working system keyring is required.
- **Artix / Arch:** `sudo pacman -U ./aeris-1.0.3-1-x86_64.pkg.tar.zst`. Pacman fetches runtime dependencies from the standard repositories. Keep the system fully updated.

Every import replaces the whole Aeris collection after review. Source exports remain untouched. Use **Delete all…** before uninstalling if you want to remove saved accounts and credentials.

Application code is MIT licensed. Bundled service artwork and the demo soundtrack retain their separate licenses; see the source archive's third-party notices.
