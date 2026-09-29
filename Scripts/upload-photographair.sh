#!/bin/bash
# Sends the archive build/PhotographAir.xcarchive to App Store Connect, for TestFlight.
#
# This is the ONLY script that sends anything. It asks before it does, and it is run by the owner
# or on his word. Before the first upload the app record must exist in App Store Connect
# (docs/TESTFLIGHT.md).
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d build/PhotographAir.xcarchive ] || { echo "No archive. Run Scripts/build-photographair.sh archive first." >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleShortVersionString" build/PhotographAir.xcarchive/Info.plist)
BUILD=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleVersion" build/PhotographAir.xcarchive/Info.plist)
echo "This sends PhotographAir $VERSION (build $BUILD) to App Store Connect."
read -r -p "Type upload to go on: " ANSWER
[ "$ANSWER" = "upload" ] || { echo "Nothing was sent."; exit 1; }
OPTIONS=$(mktemp -t photographair-upload).plist
sed 's|<string>export</string>|<string>upload</string>|' Config/PhotographAir-ExportOptions.plist > "$OPTIONS"
xcodebuild -exportArchive -archivePath build/PhotographAir.xcarchive -exportPath build/upload \
  -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates
rm -f "$OPTIONS"
