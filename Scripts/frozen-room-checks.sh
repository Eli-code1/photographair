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
# Review 1 of task 128, M3: neither folder may lie in any git checkout (this one, the main one, or any other
# worktree), so no room's data is ever one `git add` from a commit. Review 2, m2: nor inside a `.git` folder, where
# --show-toplevel fails but --git-dir still finds the repository. The test is made on the nearest folder that exists.
in_a_checkout() {
  local folder=$1
  while [[ ! -d $folder ]]; do folder=${folder:h}; done
  git -C $folder rev-parse --show-toplevel >/dev/null 2>&1 || git -C $folder rev-parse --git-dir >/dev/null 2>&1
}
if in_a_checkout $results; then
  echo "The results folder must lie outside every git checkout" >&2
  exit 2
fi
if in_a_checkout $rooms; then
  echo "The rooms folder must lie outside every git checkout" >&2
  exit 2
fi
mkdir -p $results

label=$(git -C $repo rev-parse --abbrev-ref HEAD)@$(git -C $repo rev-parse --short HEAD)

cd $repo
exec buildq run --lock --here --light --note "Offline checks on my frozen rooms" \
  --why "Each build's offline checks of the AR placement on Eli's frozen rooms; the rooms stay on this Mac, nobody waiting" \
  -- env IAM_FROZEN_ROOMS=$rooms IAM_FROZEN_RESULTS=$results IAM_FROZEN_LABEL=$label \
  swift test --package-path Packages/IndoorAirMapperCore --filter FrozenRoomChecksTests
