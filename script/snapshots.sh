#!/bin/bash
# Renders every onboarding page (light and dark) and the listing screenshots of the main window to PNGs,
# offscreen: a hostless test bundle draws windows that are never shown, with a throwaway sample library.
# No app launch, no window on screen, no focus change.
#
#   ./script/snapshots.sh [output folder]     default: build/snapshots
# Writes <out>/onboarding/<n>-light.png, <n>-dark.png and <out>/listing/<n>-<what>.png
# and <out>/screens/<screen>-light.png, -dark.png.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="${1:-$ROOT/build/snapshots}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/Laterly-local"
KEY="${ASC_KEY_PATH:-}"
AUTH=()
[ -f "$KEY" ] && AUTH=(-authenticationKeyPath "$KEY" -authenticationKeyID "${ASC_KEY_ID:-}" -authenticationKeyIssuerID "${ASC_ISSUER_ID:-}")
mkdir -p build
# The app itself too, so onboarding can show its real icon.
xcodebuild build -project Laterly.xcodeproj -scheme Laterly -configuration Debug \
  -derivedDataPath "$DERIVED" -destination 'platform=macOS' -allowProvisioningUpdates "${AUTH[@]}" > build/snapshots-app.log 2>&1 \
  || { grep -E "error:" build/snapshots-app.log | sort -u | head -20 >&2; exit 1; }
xcodebuild build-for-testing -project Laterly.xcodeproj -scheme LaterlySnapshots -configuration Debug \
  -derivedDataPath "$DERIVED" -destination 'platform=macOS' -allowProvisioningUpdates "${AUTH[@]}" > build/snapshots-build.log 2>&1 \
  || { grep -E "error:" build/snapshots-build.log | sort -u | head -20 >&2; exit 1; }
PRODUCTS="$DERIVED/Build/Products/Debug"
# Three processes side by side, each with its own throwaway library.
PIDS=()
for PART in pages light dark; do
  LATERLY_SNAPSHOT_PART=$PART LATERLY_OFFSCREEN=1 LATERLY_SNAPSHOTS_OUT="$OUT" LATERLY_APP="$PRODUCTS/Laterly.app" \
    DYLD_FRAMEWORK_PATH="$PRODUCTS:$PRODUCTS/PackageFrameworks" \
    xcrun xctest "$PRODUCTS/LaterlySnapshots.xctest" > "build/snapshots-$PART.log" 2>&1 &
  PIDS+=($!)
done
STATUS=0
for PID in "${PIDS[@]}"; do wait "$PID" || STATUS=$?; done
grep -hE "✔ Test run|✘" build/snapshots-{pages,light,dark}.log | head -20 || true
[ $STATUS -eq 0 ] && echo "✓ Snapshots in $OUT" || { echo "✗ Snapshots failed. Logs: build/snapshots-*.log" >&2; exit $STATUS; }
