#!/bin/bash
# The version and build number of a build come from one place: the newest entry of the release notes. A build number
# is used once and only goes up; a version never goes down. Every archive is tagged v<version>-build-<N>.
#
#   Scripts/release-numbers.sh print [notes file]                prints "<build> <version>" of the newest entry
#   Scripts/release-numbers.sh check <build> <version> [commit]  refuses a used or lower build number, or a lower version
#   Scripts/release-numbers.sh tag <build> <version>             prints the tag name for that build
#   Scripts/release-numbers.sh clean                             refuses changed or new files not yet committed
#
# Used build numbers are read from the tags: v<version>-build-N, build-N and testflight-<version>-N (the two early
# testflight tags carry a date, not a build number, and are left out).
set -euo pipefail

normal() { # 1.0 -> 1.0.0, so 1.0 and 1.0.0 are the same version
  local a b c
  IFS=. read -r a b c <<< "$1"
  echo "${a:-0}.${b:-0}.${c:-0}"
}
lower() { # lower <a> <b>: true when version a is lower than version b
  local x y
  x=$(normal "$1"); y=$(normal "$2")
  [ "$x" != "$y" ] && [ "$(printf '%s\n%s\n' "$x" "$y" | sort -t. -k1,1n -k2,2n -k3,3n | head -1)" = "$x" ]
}
# Each used build: "<build> <version> <tag>", from the tags of this repository.
used() {
  git tag | while read -r t; do
    case "$t" in
      v*-build-*) v=${t#v}; v=${v%-build-*}; n=${t##*-build-} ;;
      # Builds 104 and 105 were version 1.0 before version tags existed (104 was the first App Store version).
      build-*) n=${t#build-}; v=""; case "$n" in ""|*[!0-9]*) ;; *) [ "$n" -ge 104 ] && v=1.0 ;; esac ;;
      testflight-*-*) v=${t#testflight-}; v=${v%-*}; n=${t##*-} ;;
      *) continue ;;
    esac
    case "$n" in ""|*[!0-9]*) continue ;; esac
    [ "$n" -lt 100000 ] || continue
    echo "$n ${v:--} $t"
  done
}

case "${1:-}" in
  print)
    NOTES="${2:-$(cd "$(dirname "$0")/.." && pwd)/IndoorAirMapper/Resources/ReleaseNotes.json}"
    [ -f "$NOTES" ] || { echo "No release notes at $NOTES." >&2; exit 1; }
    B=$(plutil -extract 0.build raw -o - "$NOTES" 2>/dev/null || true)
    V=$(plutil -extract 0.version raw -o - "$NOTES" 2>/dev/null || true)
    [ -n "$B" ] && [ -n "$V" ] || { echo "The newest entry of $NOTES needs a \"build\" and a \"version\"." >&2; exit 1; }
    echo "$B $V"
    ;;
  check)
    B="${2:?give the build number}"; V="${3:?give the version}"; C=$(git rev-parse "${4:-HEAD}^{commit}")
    case "$B" in ""|*[!0-9]*) echo "Give a whole build number, not $B." >&2; exit 1 ;; esac
    B=$((10#$B))
    [[ "$V" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || { echo "Give a version like 1.0 or 1.0.1, not $V." >&2; exit 1; }
    HIGH=0; HIGH_V=""
    while read -r n v t; do
      if [ "$n" = "$B" ] && [ "$(git rev-parse "$t^{commit}")" != "$C" ]; then
        echo "Build $B is already the tag $t, on another commit. Give the next build number in the release notes." >&2; exit 1
      fi
      [ "$n" -gt "$HIGH" ] && HIGH=$n
      if [ "$v" != "-" ] && { [ -z "$HIGH_V" ] || lower "$HIGH_V" "$v"; }; then HIGH_V=$v; fi
    done < <(used)
    if [ "$B" -lt "$HIGH" ]; then
      echo "Build $B is lower than build $HIGH, which was already made. Give a higher build number in the release notes." >&2; exit 1
    fi
    if [ -n "$HIGH_V" ] && lower "$V" "$HIGH_V"; then
      echo "Version $V is lower than version $HIGH_V, which was already made. A version never goes down." >&2; exit 1
    fi
    echo "Build $B, version $V: not used before."
    ;;
  clean)
    # A new file not yet committed would still be built into the archive (the app target picks up every file in its
    # folders), but the tag would name a commit without it.
    LEFT=$(git status --porcelain --untracked-files=normal)
    if [ -n "$LEFT" ]; then
      echo "Commit or set aside these first, so the archive's tag names exactly what was built:" >&2
      printf '%s\n' "$LEFT" | head -10 >&2
      exit 1
    fi
    ;;
  tag)
    echo "v${3:?give the version}-build-${2:?give the build number}"
    ;;
  *)
    echo "usage: $0 print [notes] | check <build> <version> [commit] | tag <build> <version> | clean" >&2; exit 2
    ;;
esac
