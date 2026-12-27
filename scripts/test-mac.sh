#!/usr/bin/env bash
# The Mac logic tests. They have no host app, so nothing opens on screen;
# the screenshot tests draw into a window that is never shown.
#   scripts/test-mac.sh [shots-dir]    (shots-dir: also write the PNGs there)
# DerivedData stays in build/ and is deleted afterwards (keep it: KEEP_BUILD=1).
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/gen.sh
mkdir -p logs
cleanup() { [ "${KEEP_BUILD:-}" = 1 ] || { if command -v safe-rm >/dev/null || [ -x ~/.local/bin/safe-rm ]; then ~/.local/bin/safe-rm build >/dev/null 2>&1 || true; else rm -rf build; fi; }; }
trap cleanup EXIT
shots="${1:-}"
[ -z "$shots" ] || mkdir -p "$shots"
if TEST_RUNNER_VICHE_SHOTS="$shots" xcodebuild test -project Viche.xcodeproj -scheme Viche-macOS -destination 'platform=macOS' \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO >logs/test-mac.log 2>&1; then ok=1; else ok=0; fi
grep -E "^Test Case.*(passed|failed)|error:|\*\* TEST|Executed" logs/test-mac.log | grep -v "^Test Case.*passed" || true
echo "passed: $(grep -c '^Test Case.*passed' logs/test-mac.log || true)"
[ $ok = 1 ] || { tail -40 logs/test-mac.log; exit 1; }
grep -q "^Test Case.*passed" logs/test-mac.log || { echo "viche: no tests ran" >&2; exit 1; }
