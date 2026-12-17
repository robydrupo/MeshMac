#!/bin/zsh
# Regenerates the README screenshots from demo mode (fictional mesh, no radio, nothing transmitted).
# The app captures its own windows, so no Screen Recording permission is needed. It runs as a copy with its own
# bundle identifier, so an installed MeshMac (and its preferences) is never touched.
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/make-app.sh > /dev/null
work=$(mktemp -d)
cp -R build/MeshMac.app "$work/MeshMacDemo.app"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier io.github.robydrupo.MeshMac.screenshots" "$work/MeshMacDemo.app/Contents/Info.plist"
codesign --force --deep -s - "$work/MeshMacDemo.app" 2> /dev/null
"$work/MeshMacDemo.app/Contents/MacOS/MeshMac" --demo --screenshots "$work/shots" 2> /dev/null
mkdir -p docs/screenshots
for png in "$work"/shots/*.png; do
  sips -Z 1600 "$png" --out "docs/screenshots/$(basename "$png")" > /dev/null  # half of Retina size, smaller repo
done
rm -rf "$work"
ls -l docs/screenshots
