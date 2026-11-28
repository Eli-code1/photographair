#!/bin/bash
# Review 1 of task 139, I2: the newest release notes entry must be the build being archived, with its version, so
# Settings > Release notes and the About footer say the same version and App Store Connect gets the version its record
# expects. Scripts/build-photographair.sh runs this before an archive; it reads only the notes file.
#
#   Scripts/check-release-notes.sh <build number> <version> [notes file]
#
# The newest entry is the first one (the package tests keep the file newest first).
set -euo pipefail
cd "$(dirname "$0")/.."
BUILD_NUMBER="${1:?give the build number, for example 104}"
MARKETING="${2:?give the version, for example 1.0}"
NOTES="${3:-IndoorAirMapper/Resources/ReleaseNotes.json}"
[ -f "$NOTES" ] || { echo "No release notes at $NOTES." >&2; exit 1; }
NEWEST_BUILD=$(plutil -extract 0.build raw -o - "$NOTES" 2>/dev/null || true)
NEWEST_VERSION=$(plutil -extract 0.version raw -o - "$NOTES" 2>/dev/null || true)
if [ "$NEWEST_BUILD" != "$BUILD_NUMBER" ]; then
  echo "The newest release notes entry is build ${NEWEST_BUILD:-none}, but this archive is build $BUILD_NUMBER. The newest entry of $NOTES must be the build you archive, with \"version\": \"$MARKETING\"." >&2
  exit 1
fi
if [ "$NEWEST_VERSION" != "$MARKETING" ]; then
  echo "The release notes entry of build $BUILD_NUMBER says version ${NEWEST_VERSION:-none}, not $MARKETING. Make them the same: \"version\": \"$MARKETING\" in $NOTES, or archive with the version the notes say." >&2
  exit 1
fi
echo "Release notes: build $BUILD_NUMBER, version $MARKETING."
