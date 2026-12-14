#!/bin/bash
# Runs one of the five screen test pieces on a simulator, for .github/workflows/screens.yml.
# Pieces 1 to 4 are the classes listed in Scripts/ci/screen-piece-N.txt (balanced by how long each class took in the
# last release check). Piece 5 is every other screen test class, so a new class always runs, plus the app's own unit
# tests. A failed test is tried once more.
set -euo pipefail
piece="${1:?piece number 1 to 5}"
cd "$(dirname "$0")/../.."
args=()
if [ "$piece" -le 4 ]; then
  while read -r c; do [ -n "$c" ] && args+=("-only-testing:IndoorAirMapperUITests/$c"); done < "Scripts/ci/screen-piece-$piece.txt"
else
  args+=("-only-testing:IndoorAirMapperUITests" "-only-testing:IndoorAirMapperTests")
  for f in Scripts/ci/screen-piece-[1-4].txt; do
    while read -r c; do [ -n "$c" ] && args+=("-skip-testing:IndoorAirMapperUITests/$c"); done < "$f"
  done
fi
exec xcodebuild test -project IndoorAirMapper.xcodeproj -scheme IndoorAirMapper \
  -destination 'platform=iOS Simulator,name=iPad Pro 13-inch (M5),OS=latest' \
  -derivedDataPath .derivedData -resultBundlePath "screens-$piece.xcresult" \
  -retry-tests-on-failure -test-iterations 2 -quiet "${args[@]}"
