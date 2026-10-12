#!/bin/bash
# Builds the app as "PhotographAir" for the team a second developer team.
#
#   Scripts/build-photographair.sh device     build for an iPad (Debug), into .derivedData-photographair
#   Scripts/build-photographair.sh archive    make a Release archive for TestFlight, into build/PhotographAir.xcarchive
#   Scripts/build-photographair.sh export     make the file for App Store Connect from that archive, into build/export
#
# Nothing is uploaded by this script. Uploading to TestFlight is a separate step
# that the owner starts himself (see docs/TESTFLIGHT.md).
set -euo pipefail
cd "$(dirname "$0")/.."
MODE="${1:-device}"
# Every TestFlight upload needs a build number that was not used before.
# The build number is a small whole number (59, 60, ...), the same one the release notes and the What's new card
# use; the version is 0.2.0 since build 59. Give both: Scripts/build-photographair.sh archive 63 0.2.0
BUILD_NUMBER="${2:?give the build number, for example 63}"
MARKETING="${3:-0.2.0}"
COMMON=(-project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -xcconfig Config/PhotographAir.xcconfig -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$BUILD_NUMBER" MARKETING_VERSION="$MARKETING")
case "$MODE" in
  device)
    xcodebuild "${COMMON[@]}" -destination 'generic/platform=iOS' -derivedDataPath .derivedData-photographair build
    ;;
  archive)
    xcodebuild "${COMMON[@]}" -destination 'generic/platform=iOS' -configuration Release -archivePath build/PhotographAir.xcarchive archive
    ;;
  export)
    # Makes build/export/PhotographAir.ipa from the archive, signed for App Store Connect.
    # It is written to disk. Nothing is sent.
    rm -f build/export/*.ipa
    xcodebuild -exportArchive -archivePath build/PhotographAir.xcarchive -exportPath build/export \
      -exportOptionsPlist Config/PhotographAir-ExportOptions.plist -allowProvisioningUpdates
    ;;
  *)
    echo "usage: $0 device|archive|export <build number> [version]" >&2; exit 2
    ;;
esac
