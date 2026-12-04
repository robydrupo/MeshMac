#!/bin/zsh
# Builds the shared core (MeshCoreKit, MeshStore) for iOS, so the Mac work never breaks the iOS app.
# Run next to `swift test`. Uses a throwaway DerivedData folder so it does not disturb Xcode's.
set -euo pipefail
cd "$(dirname "$0")/.."
dd="${TMPDIR:-/tmp}/meshmac-ios-check"
for scheme in MeshCoreKit MeshStore; do
    echo "Building $scheme for iOS…"
    xcodebuild -scheme "$scheme" -destination 'generic/platform=iOS' -derivedDataPath "$dd" build -quiet
done
echo "Core builds for iOS."
