#!/usr/bin/env bash
set -euo pipefail
triplet=$1
mode=${2:-}
if [[ -n "$mode" && "$mode" != --dmg && "$mode" != --cross ]]; then
  printf 'Usage: %s <triplet> [--dmg|--cross]\n' "$0" >&2
  exit 1
fi
build_dir=${BUILD_DIR:-build-release}
keychain_dir=${KEYCHAIN_DIR:-build-deps/install}
vcpkg_installed_dir=${VCPKG_INSTALLED_DIR:-vcpkg_installed}
app="$build_dir/aeris.app"
mkdir -p "$app/Contents/Resources/licenses" release-assets
python3 scripts/normalize-dependencies.py "$build_dir/dependencies.json" "$vcpkg_installed_dir/$triplet"
cp "$build_dir/dependencies.json" "$app/Contents/Resources/dependencies.json"
cp LICENSE THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
python3 scripts/licenses.py "$app/Contents/Resources/licenses" --vcpkg "$vcpkg_installed_dir/$triplet" --qt "$QT_ROOT_DIR"
# macdeployqt deploys Cocoa only; include and relocate our offscreen smoke plugin.
plugins="$app/Contents/PlugIns/platforms"
mkdir -p "$plugins"
cp "$QT_ROOT_DIR/plugins/platforms/libqoffscreen.dylib" "$plugins/"
vcpkg_lib=$(cd "$vcpkg_installed_dir/$triplet/lib" && pwd)
keychain_lib=$(cd "$keychain_dir/lib" && pwd)
macdeployqt "$app" -always-overwrite "-libpath=$vcpkg_lib" "-libpath=$keychain_lib" "-executable=$plugins/libqoffscreen.dylib"
codesign --force --deep --sign - "$app"
# Every non-system dylib must now resolve inside the relocatable bundle.
expected_arch=x86_64
if [[ "$triplet" == arm64-* ]]; then
  expected_arch=arm64
fi
python3 scripts/audit-macos.py "$app" --arch "$expected_arch"
smoke_bundle() {
  local bundle=$1 platform=$2
  env -u DYLD_LIBRARY_PATH -u DYLD_FRAMEWORK_PATH \
    -u DYLD_FALLBACK_LIBRARY_PATH -u DYLD_FALLBACK_FRAMEWORK_PATH \
    PATH=/usr/bin:/bin:/usr/sbin:/sbin QT_QPA_PLATFORM="$platform" \
    QT_PLUGIN_PATH="$bundle/Contents/PlugIns" \
    QT_QPA_PLATFORM_PLUGIN_PATH="$bundle/Contents/PlugIns/platforms" \
    "$bundle/Contents/MacOS/aeris" --smoke-test
}
if [[ "$mode" != --cross ]]; then
  smoke_bundle "$app" offscreen
fi
tar -czf "release-assets/aeris_${triplet}.app.tar.gz" -C "$build_dir" aeris.app
if [[ "$mode" == --dmg ]]; then
  [[ "$triplet" == x64-osx-dynamic ]] || { printf 'Local DMG requires x64-osx-dynamic\n' >&2; exit 1; }
  python3 scripts/audit-macos.py "$app" --arch x86_64
  syft "dir:$app" -o spdx-json=release-assets/aeris_macos_x64.sbom.json
  python3 scripts/complete-sbom.py release-assets/aeris_macos_x64.sbom.json --vcpkg "$vcpkg_installed_dir/$triplet" --build "$build_dir"
  python3 scripts/check-sbom.py release-assets/aeris_macos_x64.sbom.json
  dmg_stage="$build_dir/dmg"
  rm -rf "$dmg_stage"
  mkdir -p "$dmg_stage"
  ditto "$app" "$dmg_stage/Aeris.app"
  ln -sfn /Applications "$dmg_stage/Applications"
  hdiutil create -volname Aeris -srcfolder "$dmg_stage" -ov -format UDZO release-assets/aeris_macos_x64.dmg
  mount=$(mktemp -d)
  trap 'hdiutil detach "$mount" >/dev/null 2>&1 || true; rmdir "$mount"' EXIT
  hdiutil attach -nobrowse -mountpoint "$mount" release-assets/aeris_macos_x64.dmg
  codesign --verify --deep --strict "$mount/Aeris.app"
  smoke_bundle "$mount/Aeris.app" cocoa
  hdiutil detach "$mount"
  rmdir "$mount"
  trap - EXIT
fi
