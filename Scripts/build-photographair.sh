#!/bin/bash
# Builds the app as "PhotographAir" (Config/PhotographAir.xcconfig; its team is set in Config/PhotographAir.local.xcconfig).
#
#   Scripts/build-photographair.sh device     build for an iPad (Debug), into .derivedData-photographair
#   Scripts/build-photographair.sh archive    make a Release archive for TestFlight and the App Store, into build/PhotographAir.xcarchive
#   Scripts/build-photographair.sh export     make the file for App Store Connect from that archive, into build/export
#   Scripts/build-photographair.sh simulator  a Debug build for the simulator with the key, into .derivedData-labcheck,
#                                              for the check against the lab (docs/SYNC.md, -syncTestAgainstLab)
#
# Nothing is uploaded by this script. Uploading to TestFlight is a separate step
# that the owner starts themself (the owner's release steps, kept off GitHub).
set -euo pipefail
cd "$(dirname "$0")/.."
MODE="${1:-device}"
case "$MODE" in
  device|archive|export|simulator) ;;
  *) echo "usage: $0 device|archive|export|simulator [build number] [version]" >&2; exit 2 ;;
esac
# Every TestFlight upload needs a build number that was not used before.
# The build number is a small whole number (59, 60, ...), the same one the release notes and the What's new card
# use; the version is 1.0 from build 104, the first App Store version (0.2.0 from build 59 to 103).
# 2026-12-14: both come from the newest release notes entry (Scripts/release-numbers.sh), so nobody types them:
# Scripts/build-photographair.sh archive
# Giving them still works (Scripts/build-photographair.sh archive 107 1.0); an archive checks they match the notes.
NOTES_BUILD=""; NOTES_VERSION=""
read -r NOTES_BUILD NOTES_VERSION < <(Scripts/release-numbers.sh print || true) || true
BUILD_NUMBER="${2:-$NOTES_BUILD}"
MARKETING="${3:-$NOTES_VERSION}"
case "$BUILD_NUMBER" in
  ""|*[!0-9]*) echo "Give a whole build number." >&2; exit 2 ;;
esac
if [ "$MODE" = export ]; then
  ARCHIVE_INFO=build/PhotographAir.xcarchive/Info.plist
  [ -f "$ARCHIVE_INFO" ] || { echo "No archive to export." >&2; exit 1; }
  ARCHIVED_BUILD=$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$ARCHIVE_INFO")
  ARCHIVED_VERSION=$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$ARCHIVE_INFO")
  if [ "$ARCHIVED_BUILD" != "$BUILD_NUMBER" ] || [ "$ARCHIVED_VERSION" != "$MARKETING" ]; then
    echo "The archive is $ARCHIVED_VERSION (build $ARCHIVED_BUILD). Expected $MARKETING (build $BUILD_NUMBER)." >&2
    exit 1
  fi
  xcodebuild -exportArchive -archivePath build/PhotographAir.xcarchive -exportPath build/export \
    -exportOptionsPlist Config/PhotographAir-ExportOptions.plist -allowProvisioningUpdates
  exit
fi
# Review 1 of task 139, I2: an archive is made only for the newest release notes entry, with its version.
# 2026-12-14: the build number is used once and only goes up, the version never goes down, and the archive is made from
# a commit with nothing left unsaved, so its tag (v<version>-build-<N>) names exactly what was built.
if [ "$MODE" = archive ]; then
  Scripts/check-release-notes.sh "$BUILD_NUMBER" "$MARKETING"
  Scripts/release-numbers.sh check "$BUILD_NUMBER" "$MARKETING"
  Scripts/release-numbers.sh clean
  BUILT=$(git rev-parse HEAD)
fi
# Task 81: the key the app sends to the lab with (docs/SYNC.md). It lives in the Mac's Keychain only, never in a
# file of the repository, and it is never printed: xcodebuild echoes settings given on its command line, so the key
# goes in through a temporary xcconfig (readable by the owner only, removed when the script ends) that includes the
# PhotographAir one. Without the Keychain item the build is made all the same, with sync off: Settings then says
# "Sync is not set up in this build". The owner adds the item once the lab has a write-only account:
#   security add-generic-password -a app -s photographair-app-api-key -w
LABKEY_API_KEY="$(security find-generic-password -a app -s photographair-app-api-key -w 2>/dev/null || true)"
if [ -z "$LABKEY_API_KEY" ]; then
  echo "No key in the Keychain (photographair-app-api-key): building with sync off."
fi
SETTINGS_DIR="$(mktemp -d -t photographair-build)"
SETTINGS="$SETTINGS_DIR/settings.xcconfig"
trap 'rm -f "$SETTINGS"; rmdir "$SETTINGS_DIR"' EXIT
(umask 077; : > "$SETTINGS")
{
  echo "#include \"$PWD/Config/PhotographAir.xcconfig\""
  echo "LABKEY_API_KEY = $LABKEY_API_KEY"
} > "$SETTINGS"
unset LABKEY_API_KEY
COMMON=(-project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper -xcconfig "$SETTINGS" -allowProvisioningUpdates CURRENT_PROJECT_VERSION="$BUILD_NUMBER" MARKETING_VERSION="$MARKETING")
case "$MODE" in
  device)
    xcodebuild "${COMMON[@]}" -destination 'generic/platform=iOS' -derivedDataPath .derivedData-photographair build
    ;;
  simulator)
    xcodebuild "${COMMON[@]}" -destination 'generic/platform=iOS Simulator' -configuration Debug -derivedDataPath .derivedData-labcheck build
    ;;
  archive)
    # Audit APP-11: the last archive goes aside first, so a failed archive leaves nothing at the path the upload reads.
    # Review of task 93, F6: one previous archive only; the one before it goes to the Trash, so archives don't pile up.
    if [ -d build/PhotographAir.xcarchive ]; then
      if [ -d build/PhotographAir-previous.xcarchive ]; then
        mv build/PhotographAir-previous.xcarchive "$HOME/.Trash/PhotographAir-previous-$(date +%Y%m%d-%H%M%S).xcarchive"
      fi
      mv build/PhotographAir.xcarchive build/PhotographAir-previous.xcarchive
    fi
    xcodebuild "${COMMON[@]}" -destination 'generic/platform=iOS' -configuration Release -archivePath build/PhotographAir.xcarchive archive
    TAG=$(Scripts/release-numbers.sh tag "$BUILD_NUMBER" "$MARKETING")
    # The tag goes on the commit that was built; anything committed or changed meanwhile means it can't be named.
    if [ "$(git rev-parse HEAD)" != "$BUILT" ] || ! Scripts/release-numbers.sh clean; then
      echo "The worktree changed while the archive was made, so it isn't tagged. Archive again from a quiet worktree." >&2
      exit 1
    fi
    if [ "$(git rev-parse -q --verify "$TAG^{commit}" || true)" != "$BUILT" ]; then
      git tag -a "$TAG" "$BUILT" -m "PhotographAir $MARKETING (build $BUILD_NUMBER)"
    fi
    echo "Archived and tagged $TAG. With the release gate passed: push build-2, record the pass"
    echo "(Scripts/ci/record-gate-pass.sh $TAG <tests passed>), then push $TAG."
    ;;
esac
