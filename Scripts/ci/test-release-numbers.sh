#!/bin/bash
# Checks Scripts/release-numbers.sh in a throwaway git repository with made-up tags, so it never reads the real tags.
#   Scripts/ci/test-release-numbers.sh
set -euo pipefail
SCRIPT="$(cd "$(dirname "$0")/.." && pwd)/release-numbers.sh"
# A fresh temporary folder each run; the system clears its temporary folders, so nothing here deletes anything.
T="$(mktemp -d -t release-numbers-test)"
cd "$T"
git init -q .
git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m one
FIRST=$(git rev-parse HEAD)
for t in build-105 testflight-0.2.0-89 testflight-0.1.0-202609290648 v1.0-build-107; do git tag "$t" "$FIRST"; done
git -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m two
SECOND=$(git rev-parse HEAD)
cat > notes.json <<'EOF'
[{"build": 106, "date": "2026-12-01", "version": "1.0", "title": "A", "lines": ["a"]},
 {"build": 103, "date": "2026-11-27", "title": "B", "lines": ["b"]}]
EOF

failures=0
expect() { # expect <0|1> <text the output must contain> <command...>
  local want=$1 text=$2; shift 2
  local out rc=0
  out=$("$@" 2>&1) || rc=$?
  if { [ "$want" = 0 ] && [ "$rc" != 0 ]; } || { [ "$want" = 1 ] && [ "$rc" = 0 ]; } || [[ "$out" != *"$text"* ]]; then
    echo "FAILED: $* (exit $rc, wanted $want, wanted \"$text\"): $out"
    failures=$((failures + 1))
  fi
}

expect 0 "106 1.0" "$SCRIPT" print notes.json
expect 1 "lower than build 107" "$SCRIPT" check 104 1.0 "$SECOND"
expect 1 "already" "$SCRIPT" check 107 1.0 "$SECOND"
expect 0 "" "$SCRIPT" check 107 1.0 "$FIRST"
expect 0 "" "$SCRIPT" check 108 1.0 "$SECOND"
expect 1 "lower than version 1.0" "$SCRIPT" check 108 0.9 "$SECOND"
expect 1 "version" "$SCRIPT" check 108 1.0x "$SECOND"
expect 1 "whole" "$SCRIPT" check 10a 1.0 "$SECOND"
expect 0 "v1.0.1-build-108" "$SCRIPT" tag 108 1.0.1

if [ "$failures" != 0 ]; then echo "$failures release number checks failed"; exit 1; fi
echo "all release number checks passed"
