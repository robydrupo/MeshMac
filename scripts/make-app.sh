#!/bin/zsh
# Builds MeshMac.app: release build of the MeshMac product, bundle, icon, signature with the App Sandbox entitlements.
#
#   scripts/make-app.sh                 # sign with "Apple Development", else "MeshMac Local Signing", else ad-hoc
#   SIGN_IDENTITY="MeshMac Local Signing" scripts/make-app.sh
#   scripts/make-app.sh --install       # also copy to /Applications
#
# Ad-hoc signing ("-") works but changes identity on every build, so the Keychain asks again each time.
# A stable identity (Apple Development, or a self-signed code-signing certificate) avoids that.
set -euo pipefail
cd "$(dirname "$0")/.."

identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
  identity=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
fi
if [[ -z "$identity" ]]; then
  # A self-signed "MeshMac Local Signing" certificate (Keychain Access → Certificate Assistant): untrusted, but a
  # stable identity, which is all a locally used app needs.
  identity=$(security find-identity -p codesigning | awk -F'"' '/MeshMac Local Signing/ {print $2; exit}')
fi
[[ -z "$identity" ]] && identity="-"

echo "building release…"
swift build -c release --product MeshMac
bin=$(swift build -c release --show-bin-path)/MeshMac

app=build/MeshMac.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/MeshMac"
cp packaging/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
sed "s/BUILD_NUMBER/$(git rev-list --count HEAD)/" packaging/Info.plist > "$app/Contents/Info.plist"

echo "signing with: ${identity/-/ad-hoc}"
codesign --force --options runtime --entitlements packaging/MeshMac.entitlements --sign "$identity" "$app"
codesign --verify --strict "$app"
echo "built $app"

if [[ "${1:-}" == "--install" ]]; then
  rm -rf /Applications/MeshMac.app
  cp -R "$app" /Applications/
  # Register with Launch Services so Finder, Spotlight and the Dock pick up the new version and its icon.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/MeshMac.app
  touch /Applications/MeshMac.app
  echo "installed /Applications/MeshMac.app"
fi
