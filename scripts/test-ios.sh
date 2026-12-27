#!/usr/bin/env bash
# iPhone unit + UI tests in a throwaway simulator of their own, deleted
# afterwards (never the shared "iPhone 17"). Simulators run headless: no
# Simulator.app window opens.
#   scripts/test-ios.sh [shots-dir]   (shots-dir: also save iPhone screenshots there)
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/gen.sh
mkdir -p logs
shots="${1:-}"
phone=
cleanup() {
  [ -z "$phone" ] || { xcrun simctl shutdown "$phone" 2>/dev/null || true; xcrun simctl delete "$phone" 2>/dev/null || true; }
  [ "${KEEP_BUILD:-}" = 1 ] || { if [ -x ~/.local/bin/safe-rm ]; then ~/.local/bin/safe-rm build >/dev/null 2>&1 || true; else rm -rf build; fi; }
}
trap cleanup EXIT
runtime="$(xcrun simctl list runtimes available -j | /usr/bin/python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x["platform"]=="iOS"]; print(r[-1]["identifier"])')"
devtype="$(xcrun simctl list devicetypes -j | /usr/bin/python3 -c '
import json,sys
names=[d["identifier"] for d in json.load(sys.stdin)["devicetypes"] if d["productFamily"]=="iPhone" and "Pro" in d["name"] and "Max" not in d["name"]]
print(names[-1])')"
phone="$(xcrun simctl create "Viche tests $$" "$devtype" "$runtime")"
echo "simulator: $phone ($devtype)"
if xcodebuild test -project Viche.xcodeproj -scheme Viche-iOS -destination "platform=iOS Simulator,id=$phone" \
  -derivedDataPath build -resultBundlePath build/ios.xcresult CODE_SIGNING_ALLOWED=NO -parallel-testing-enabled NO >logs/test-ios.log 2>&1; then ok=1; else ok=0; fi
grep -E "^Test Case.*(passed|failed)|error:|\*\* TEST" logs/test-ios.log | grep -v "^Test Case.*passed" || true
echo "passed: $(grep -c '^Test Case.*passed' logs/test-ios.log || true)"
if [ -n "$shots" ]; then
  mkdir -p "$shots"
  app="$(find build/Build/Products -path '*iphonesimulator/Viche.app' -maxdepth 3 | head -1)"
  xcrun simctl boot "$phone" 2>/dev/null || true
  xcrun simctl install "$phone" "$app"
  xcrun simctl status_bar "$phone" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 2>/dev/null || true
  for look in light dark; do
    xcrun simctl ui "$phone" appearance "$look"
    for mode in normal settingUp; do
      xcrun simctl terminate "$phone" ai.my2b.viche 2>/dev/null || true
      xcrun simctl launch "$phone" ai.my2b.viche -VicheDemo YES -VicheDemoMode "$mode" -VicheOpenRoom "" >/dev/null
      sleep 4
      xcrun simctl io "$phone" screenshot "$shots/iphone-$mode-$look.png" >/dev/null 2>&1
    done
    for room in family:11111111-0000-4000-8000-000000000001 builds:11111111-0000-4000-8000-000000000003 dm:11111111-0000-4000-8000-000000000002; do
      xcrun simctl terminate "$phone" ai.my2b.viche 2>/dev/null || true
      xcrun simctl launch "$phone" ai.my2b.viche -VicheDemo YES -VicheOpenRoom "${room#*:}" >/dev/null
      sleep 5
      xcrun simctl io "$phone" screenshot "$shots/iphone-${room%%:*}-$look.png" >/dev/null 2>&1
    done
  done
fi
[ $ok = 1 ] || { tail -40 logs/test-ios.log; exit 1; }
grep -q "^Test Case.*passed" logs/test-ios.log || { echo "viche: no tests ran" >&2; exit 1; }
