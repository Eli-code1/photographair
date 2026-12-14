#!/bin/bash
# After the release gate passed on our own machines, marks that commit on GitHub as passed, so the version tag's
# Screen tests run there doesn't repeat it. Only the repository owner's mark counts (.github/workflows/screens.yml).
# Record the pass before pushing the tag: a tag pushed first runs the full screen suite on GitHub (the safe side).
#
#   Scripts/ci/record-gate-pass.sh [--dry-run] <version tag or commit> <tests passed>
#   Scripts/ci/record-gate-pass.sh v1.0-build-107 412
set -euo pipefail
cd "$(dirname "$0")/../.."
DRY=""
if [ "${1:-}" = --dry-run ]; then DRY=1; shift; fi
REF="${1:?give the version tag or commit the gate passed}"
COUNT="${2:?give the number of screen and app tests that passed}"
case "$COUNT" in ""|*[!0-9]*) echo "Give the number of tests as a whole number above 0." >&2; exit 2 ;; esac
[ $((10#$COUNT)) -gt 0 ] || { echo "Give the number of tests as a whole number above 0: a pass of no tests is no pass." >&2; exit 2; }
COMMIT=$(git rev-parse "$REF^{commit}")
git fetch -q origin build-2
if ! git merge-base --is-ancestor "$COMMIT" origin/build-2; then
  echo "$REF ($COMMIT) is not on GitHub's build-2 yet. Push build-2 first, then record the pass, then push the tag." >&2
  exit 1
fi
REPO=$(gh repo view --json nameWithOwner --jq .nameWithOwner)
ARGS=(api -X POST "repos/$REPO/statuses/$COMMIT" -f state=success -f "context=release gate / screens"
  -f "description=All $COUNT screen and app tests passed")
if [ -n "$DRY" ]; then echo "gh ${ARGS[*]}"; exit 0; fi
gh "${ARGS[@]}" --jq '"Recorded: " + .context + ", " + .description'
