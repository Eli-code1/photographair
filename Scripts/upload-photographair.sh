#!/bin/bash
# Sends the archive build/PhotographAir.xcarchive to App Store Connect.
#
# This is the ONLY script that sends anything. It asks before it does, and it is run by the owner
# or on their word. Before the first upload the app record must exist in App Store Connect
# (the owner's release steps, kept off GitHub).
set -euo pipefail
cd "$(dirname "$0")/.."
# Audit APP-11: the build number meant is given, and the archive must be that build, so an old archive left by a
# failed archive step is never offered.
USAGE="Usage: $0 testflight-internal|app-store <build number>"
[ "$#" -eq 2 ] || { echo "$USAGE" >&2; exit 2; }
MODE="$1"
EXPECTED_BUILD="$2"
case "$MODE" in
  testflight-internal) DESTINATION="internal TestFlight"; CONFIRMATION="upload" ;;
  app-store) DESTINATION="App Store Connect for public release review"; CONFIRMATION="upload app store" ;;
  *) echo "$USAGE" >&2; exit 2 ;;
esac
[[ "$EXPECTED_BUILD" =~ ^[0-9]+$ ]] || { echo "$USAGE" >&2; exit 2; }
# Audit APP-11: the yes is a person's at the keyboard, never a pipe's (agents share this Mac).
[ -t 0 ] || { echo "Run this at a keyboard: the question below can't be answered by a pipe. Nothing was sent." >&2; exit 1; }
[ -d build/PhotographAir.xcarchive ] || { echo "No archive. Run Scripts/build-photographair.sh archive <build number> first." >&2; exit 1; }
VERSION=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleShortVersionString" build/PhotographAir.xcarchive/Info.plist)
BUILD=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleVersion" build/PhotographAir.xcarchive/Info.plist)
[ "$BUILD" = "$EXPECTED_BUILD" ] || { echo "The archive is build $BUILD, not $EXPECTED_BUILD. Archive build $EXPECTED_BUILD first. Nothing was sent." >&2; exit 1; }
# Review of task 98: another session may archive into the same folder while the question waits, so the archive is
# read again right before it goes and must be the one the person said yes to.
ARCHIVE_STAMP=$(stat -f %m build/PhotographAir.xcarchive/Info.plist)
echo "This sends PhotographAir $VERSION (build $BUILD) to $DESTINATION."
read -r -p "Type '$CONFIRMATION' to go on: " ANSWER
[ "$ANSWER" = "$CONFIRMATION" ] || { echo "Nothing was sent."; exit 1; }
OPTIONS=$(mktemp -t photographair-upload)
trap 'rm -f "$OPTIONS"' EXIT
cp Config/PhotographAir-ExportOptions.plist "$OPTIONS"
/usr/libexec/PlistBuddy -c 'Set :destination upload' "$OPTIONS"
if [ "$MODE" = app-store ]; then
  /usr/libexec/PlistBuddy -c 'Set :testFlightInternalTestingOnly false' "$OPTIONS"
fi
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
# Review of task 101 (minor 2): an archive gone by now says so, and that nothing was sent.
[ -f build/PhotographAir.xcarchive/Info.plist ] || {
  echo "The archive is gone (another build may have removed it while the question waited). Nothing was sent." >&2; exit 1; }
STILL_VERSION=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleShortVersionString" build/PhotographAir.xcarchive/Info.plist 2>/dev/null) || true
STILL_BUILD=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleVersion" build/PhotographAir.xcarchive/Info.plist 2>/dev/null) || true
STILL_STAMP=$(stat -f %m build/PhotographAir.xcarchive/Info.plist 2>/dev/null) || true
[ "$STILL_VERSION" = "$VERSION" ] && [ "$STILL_BUILD" = "$BUILD" ] && [ "$STILL_STAMP" = "$ARCHIVE_STAMP" ] || {
  echo "The archive changed while the question waited (it is now build ${STILL_BUILD:-none}). Nothing was sent." >&2; exit 1; }
xcodebuild -exportArchive -archivePath build/PhotographAir.xcarchive -exportPath build/upload \
  -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates "${SIGN_IN[@]+"${SIGN_IN[@]}"}"
