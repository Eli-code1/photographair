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
# An App Store Connect API key, when the owner made one, signs in without the Xcode account (which
# signs itself out now and then). Both files stay outside the repository: the settings file holds
# KEY_ID=... and ISSUER_ID=... and the key is the .p8 file App Store Connect gave. The key is never printed.
KEY_SETTINGS="$HOME/.appstoreconnect/photographair-upload.conf"
SIGN_IN=()
if [ -f "$KEY_SETTINGS" ]; then
  KEY_ID=$(sed -n 's/^KEY_ID=//p' "$KEY_SETTINGS")
  ISSUER_ID=$(sed -n 's/^ISSUER_ID=//p' "$KEY_SETTINGS")
  KEY_FILE="$HOME/.appstoreconnect/private_keys/AuthKey_$KEY_ID.p8"
  [ -n "$KEY_ID" ] && [ -n "$ISSUER_ID" ] && [ -f "$KEY_FILE" ] || {
    echo "The key settings in $KEY_SETTINGS are incomplete, or $KEY_FILE is missing. Nothing was sent." >&2; exit 1; }
  SIGN_IN=(-authenticationKeyPath "$KEY_FILE" -authenticationKeyID "$KEY_ID" -authenticationKeyIssuerID "$ISSUER_ID")
  echo "Signing in with the App Store Connect key $KEY_ID."
else
  echo "Signing in with the Xcode account (no key settings at $KEY_SETTINGS)."
fi
xcodebuild -exportArchive -archivePath build/PhotographAir.xcarchive -exportPath build/upload \
  -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates "${SIGN_IN[@]+"${SIGN_IN[@]}"}"
rm -f "$OPTIONS"
