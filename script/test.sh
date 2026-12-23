#!/bin/bash
# Runs Laterly's tests:
#   1. the engine package (Swift Testing): extractor fixtures, storage and search, fetch queue;
#   2. the app's unit tests (reader rendering, contrast table) through xcodebuild.
#
#   ./script/test.sh            everything
#   ./script/test.sh --package  only the package tests (fast, no app build)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
SCRATCH="$HOME/Library/Developer/Xcode/DerivedData/Laterly-local/spm"

echo "▸ Package tests"
(cd Packages/LaterlyKit && swift test --scratch-path "$SCRATCH" 2>&1 | grep -E "✔ Test run|✘|error:|passed after|failed after" )

[ "${1:-}" = "--package" ] && exit 0

echo "▸ App tests"
# Hostless test bundle (reader renderer and design tokens compiled in). It runs with xctest directly:
# no app launch, no window, and no dependence on the shared test manager.
KEY="${ASC_KEY_PATH:-}"
AUTH=()
[ -f "$KEY" ] && AUTH=(-authenticationKeyPath "$KEY" -authenticationKeyID "${ASC_KEY_ID:-}" -authenticationKeyIssuerID "${ASC_ISSUER_ID:-}")
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/Laterly-local"
mkdir -p build
xcodebuild build-for-testing -project Laterly.xcodeproj -scheme Laterly -configuration Debug \
  -derivedDataPath "$DERIVED" -destination 'platform=macOS' -allowProvisioningUpdates "${AUTH[@]}" > build/build-for-testing.log 2>&1 \
  || { grep -E "error:" build/build-for-testing.log | sort -u | head -20 >&2; exit 1; }
set +e
xcrun xctest "$DERIVED/Build/Products/Debug/LaterlyTests.xctest" > build/last-test.log 2>&1
STATUS=$?
set -e
grep -E "✔ Test run|✘" build/last-test.log | head -40
[ $STATUS -eq 0 ] && echo "✓ All tests passed" || { echo "✗ App tests failed. Log: build/last-test.log" >&2; exit $STATUS; }
