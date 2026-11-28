#!/bin/zsh
# Task 128: the offline checks C1 to C5 on the frozen copies of the owner's rooms, once per build.
# Usage: Scripts/frozen-room-checks.sh <folder of room folders> <results folder outside the repository>
# Example: Scripts/frozen-room-checks.sh ~/Downloads/roomMapper-device-data/frozen-test-rooms \
#            ~/Downloads/roomMapper-device-data/frozen-test-results
# The rooms are read in place and stay on this Mac (--here). Each run writes one results file to the results folder and
# compares it with the newest earlier one there; the first run makes the baseline. Printed lines name rooms by letter.
# See docs/PLACEMENT-GUIDANCE.md, "Task 128".
set -euo pipefail

if [[ $# -ne 2 ]]; then
  echo "Usage: $0 <folder of room folders> <results folder outside the repository>" >&2
  exit 2
fi
rooms=${1:A}
results=${2:A}
repo=${0:A:h:h}

if [[ ! -d $rooms ]]; then
  echo "No folder of rooms at $rooms" >&2
  exit 2
fi
case $results/ in
  $repo/*) echo "The results folder must lie outside the repository" >&2; exit 2 ;;
esac
case $rooms/ in
  $repo/*) echo "The rooms folder must lie outside the repository" >&2; exit 2 ;;
esac
mkdir -p $results

label=$(git -C $repo rev-parse --abbrev-ref HEAD)@$(git -C $repo rev-parse --short HEAD)

cd $repo
exec buildq run --lock --here --light --note "Offline checks on my frozen rooms" \
  --why "Each build's offline checks of the AR placement on Eli's frozen rooms; the rooms stay on this Mac, nobody waiting" \
  -- env IAM_FROZEN_ROOMS=$rooms IAM_FROZEN_RESULTS=$results IAM_FROZEN_LABEL=$label \
  swift test --package-path Packages/IndoorAirMapperCore --filter FrozenRoomChecksTests
