#!/bin/zsh
# make-old-room-folder.sh <tag> <scratch folder> : audit TEST-8. Copies the package of a build's tag into <scratch folder>
# and puts the maker test in it. Then run, from <scratch folder>/Packages/IndoorAirMapperCore:
#   buildq run --lock --note "A room folder as build NN wrote it" -- swift test --package-path . --filter MakeOldRoomFolder
# and copy Generated/room-folder-build-96 (rename it for the build) into
# Packages/IndoorAirMapperCore/Tests/IndoorAirMapperCoreTests/Fixtures/ with a README. Never regenerate a kept folder.
set -e
TAG=$1; OUT=$2
[[ -n $TAG && -n $OUT ]] || { echo "usage: $0 <tag> <scratch folder>"; exit 2; }
ROOT=$(git -C "$(dirname $0)" rev-parse --show-toplevel)
mkdir -p "$OUT"
git -C "$ROOT" archive "$TAG" Packages/IndoorAirMapperCore | tar -x -C "$OUT"
cp "$ROOT/Tools/MakeOldRoomFolder.swift.txt" "$OUT/Packages/IndoorAirMapperCore/Tests/IndoorAirMapperCoreTests/MakeOldRoomFolder.swift"
echo "ready: $OUT/Packages/IndoorAirMapperCore"
