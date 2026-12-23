#!/bin/bash
# Build Shelfwright and launch the freshly built .app bundle.
#
#   ./script/build_and_run.sh              Debug build, quit any running Shelfwright, launch it.
#   ./script/build_and_run.sh --release    Build the Release configuration instead.
#   ./script/build_and_run.sh --fixtures   Launch with the generated sample library (Debug only;
#                                          it lives in "Shelfwright Fixtures", never the real library).
#   ./script/build_and_run.sh --build-only Build, don't launch.
#
# DerivedData lives outside the SMB drive (~/Library/Developer/Xcode/DerivedData/Shelfwright-local):
# a DerivedData folder on the share breaks code signing and the index store.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
CONFIGURATION="Debug"
LAUNCH_ARGS=()
LAUNCH=1
for arg in "$@"; do
  case "$arg" in
    --release) CONFIGURATION="Release" ;;
    --fixtures) LAUNCH_ARGS+=(-ShelfwrightFixtures YES) ;;
    --build-only) LAUNCH=0 ;;
    -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    *) LAUNCH_ARGS+=("$arg") ;;
  esac
done

DERIVED="$HOME/Library/Developer/Xcode/DerivedData/Shelfwright-local"
APP="$DERIVED/Build/Products/$CONFIGURATION/Shelfwright.app"

# MaclovingKit is a private GitHub package: resolve it with the login keychain's GitHub
# credentials (without changing global git configuration).
if [ ! -d "$DERIVED/SourcePackages/checkouts/MaclovingKit" ]; then
  echo "▸ Resolving packages"
  GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=credential.helper GIT_CONFIG_VALUE_0= \
  GIT_CONFIG_KEY_1=credential.helper GIT_CONFIG_VALUE_1=osxkeychain \
  xcodebuild -resolvePackageDependencies -project Shelfwright.xcodeproj -scheme Shelfwright \
    -derivedDataPath "$DERIVED" -scmProvider system >/dev/null
fi

echo "▸ Building ($CONFIGURATION)"
mkdir -p "$ROOT/build"
set +e
xcodebuild -project Shelfwright.xcodeproj -scheme Shelfwright -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED" -destination 'platform=macOS' -skipPackageUpdates -allowProvisioningUpdates \
  build > "$ROOT/build/last-build.log" 2>&1
STATUS=$?
set -e
if [[ $STATUS -ne 0 ]]; then
  grep -E "error:" "$ROOT/build/last-build.log" | sort -u | head -40 >&2 || true
  echo "✗ Build failed. Full log: build/last-build.log" >&2
  exit $STATUS
fi
WARNINGS=$( { grep -E "^/.*warning:" "$ROOT/build/last-build.log" || true; } | sort -u | wc -l | tr -d ' ')
echo "✓ Build succeeded ($WARNINGS warnings) → $APP"
[[ $LAUNCH == 1 ]] || exit 0

if pgrep -x Shelfwright >/dev/null 2>&1; then
  osascript -e 'tell application id "com.macloving.shelfwright" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 50); do pgrep -x Shelfwright >/dev/null 2>&1 || break; sleep 0.1; done
fi
open -n "$APP" --args "${LAUNCH_ARGS[@]+"${LAUNCH_ARGS[@]}"}"
echo "▸ Launched Shelfwright"
