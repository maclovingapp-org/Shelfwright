#!/bin/bash
# Runs Shelfwright's tests: the core package (Swift Testing, against real fixture books) and the
# app's unit tests. Neither takes over the mouse or keyboard.
#
#   ./script/test.sh          both
#   ./script/test.sh --core   the core package only
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/Shelfwright-local"

echo "▸ Core package tests"
(cd Packages/ShelfwrightCore && swift test --scratch-path "$DERIVED/spm")
[[ "${1:-}" == "--core" ]] && exit 0

echo "▸ App unit tests"
xcodebuild test -project Shelfwright.xcodeproj -scheme Shelfwright -configuration Debug \
  -derivedDataPath "$DERIVED" -destination 'platform=macOS' -skipPackageUpdates -allowProvisioningUpdates \
  -only-testing:ShelfwrightTests 2>&1 | tee "$ROOT/build/last-test.log" | grep -E "Test (Suite|case)|✔|✘|passed|failed|error:" | tail -40
