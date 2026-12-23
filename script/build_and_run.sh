#!/bin/bash
# Build Laterly and launch the freshly built .app bundle.
#
#   ./script/build_and_run.sh              Debug build, quit any running Laterly, launch it.
#   ./script/build_and_run.sh --release    Build the Release configuration instead.
#   ./script/build_and_run.sh --fixtures   Debug build with the sample library (never touches your library).
#   ./script/build_and_run.sh --no-launch  Build only.
#
# DerivedData lives outside the SMB drive (~/Library/Developer/Xcode/DerivedData/Laterly-local): a DerivedData
# folder on the drive breaks code signing. Heavy builds go through the shared build slots when they exist.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

CONFIGURATION=Debug
LAUNCH=1
ARGS=()
for arg in "$@"; do
  case "$arg" in
    --release) CONFIGURATION=Release ;;
    --fixtures) ARGS+=(--fixtures) ;;
    --no-launch) LAUNCH=0 ;;
    -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
    *) echo "Unknown option: $arg" >&2; exit 2 ;;
  esac
done

DERIVED="$HOME/Library/Developer/Xcode/DerivedData/Laterly-local"
APP="$DERIVED/Build/Products/$CONFIGURATION/Laterly.app"
LOG="$ROOT/build/last-build.log"
mkdir -p "$ROOT/build"
KEY="${ASC_KEY_PATH:-}"
AUTH=()
[ -f "$KEY" ] && AUTH=(-authenticationKeyPath "$KEY" -authenticationKeyID "${ASC_KEY_ID:-}" -authenticationKeyIssuerID "${ASC_ISSUER_ID:-}")

command -v xcodegen >/dev/null && xcodegen generate --quiet

echo "▸ Building ($CONFIGURATION)"
set +e
xcodebuild -project Laterly.xcodeproj -scheme Laterly -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED" -destination 'platform=macOS' -allowProvisioningUpdates "${AUTH[@]}" build > "$LOG" 2>&1
STATUS=$?
set -e
if [ $STATUS -ne 0 ]; then
  grep -E "error:" "$LOG" | sort -u | head -40 >&2 || true
  echo "✗ Build failed. Full log: build/last-build.log" >&2
  exit $STATUS
fi
WARNINGS=$( { grep -E "^/.*warning:" "$LOG" || true; } | sort -u | wc -l | tr -d ' ')
echo "✓ Built ($WARNINGS warnings) → $APP"
[ $LAUNCH -eq 1 ] || exit 0

if pgrep -x Laterly >/dev/null; then
  osascript -e 'tell application id "com.macloving.laterly" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 50); do pgrep -x Laterly >/dev/null || break; sleep 0.1; done
fi
open -n "$APP" --args "${ARGS[@]}"
echo "✓ Laterly launched"
