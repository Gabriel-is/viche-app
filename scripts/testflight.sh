#!/usr/bin/env bash
# Archive Viche and upload it to TestFlight (iPhone, or the Mac app).
# Gabe's step: it needs his Apple team and his App Store Connect API key.
#
#   VICHE_TEAM_ID=<team id> \
#   ASC_KEY_ID=<key id> ASC_ISSUER_ID=<issuer id> ASC_KEY_PATH=~/.appstoreconnect/AuthKey_<key id>.p8 \
#   scripts/testflight.sh [ios|macos]
#
# Xcode creates the signing certificates and profiles itself
# (-allowProvisioningUpdates). Uploading to TestFlight costs nothing.
set -euo pipefail
cd "$(dirname "$0")/.."
platform="${1:-ios}"
: "${VICHE_TEAM_ID:?set VICHE_TEAM_ID (developer.apple.com > Membership details)}"
: "${ASC_KEY_ID:?set ASC_KEY_ID}" "${ASC_ISSUER_ID:?set ASC_ISSUER_ID}" "${ASC_KEY_PATH:?set ASC_KEY_PATH}"
./scripts/gen.sh
case "$platform" in
  ios) scheme=Viche-iOS; dest='generic/platform=iOS' ;;
  macos) scheme=Viche-macOS; dest='generic/platform=macOS' ;;
  *) echo "ios or macos?" >&2; exit 1 ;;
esac
build_number="$(date +%Y%m%d%H%M)"
auth=(-allowProvisioningUpdates -authenticationKeyPath "$ASC_KEY_PATH" -authenticationKeyID "$ASC_KEY_ID" -authenticationKeyIssuerID "$ASC_ISSUER_ID")
cleanup() { [ -x ~/.local/bin/safe-rm ] && ~/.local/bin/safe-rm build >/dev/null 2>&1 || true; }
trap cleanup EXIT
mkdir -p build logs
xcodebuild archive -project Viche.xcodeproj -scheme "$scheme" -destination "$dest" -configuration Release \
  -archivePath "build/Viche-$platform.xcarchive" -derivedDataPath build/dd \
  DEVELOPMENT_TEAM="$VICHE_TEAM_ID" CURRENT_PROJECT_VERSION="$build_number" "${auth[@]}" >"logs/archive-$platform.log" 2>&1 \
  || { tail -40 "logs/archive-$platform.log"; exit 1; }
cat >build/ExportOptions.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>upload</string>
  <key>teamID</key><string>$VICHE_TEAM_ID</string>
  <key>signingStyle</key><string>automatic</string>
</dict></plist>
EOF
xcodebuild -exportArchive -archivePath "build/Viche-$platform.xcarchive" -exportOptionsPlist build/ExportOptions.plist \
  -exportPath build/export "${auth[@]}" >"logs/upload-$platform.log" 2>&1 || { tail -40 "logs/upload-$platform.log"; exit 1; }
echo "Uploaded Viche ($platform) build $build_number. It shows in TestFlight after Apple's processing (about 10-30 minutes):"
echo "https://appstoreconnect.apple.com/apps"
