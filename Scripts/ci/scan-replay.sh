#!/bin/bash
set -euo pipefail
src="$(cd "$(dirname "$0")/../../Packages/IndoorAirMapperCore/Sources/IndoorAirMapperCore" && pwd)"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -D DEBUG -swift-version 6 "$src/Geometry/CameraOnlyLiveEdgePlan.swift" \
  "$src/Support/ScanStartup.swift" "$src/Support/ScanReplay.swift" \
  "$(dirname "$0")/../ScanReplay/main.swift" -o "$tmp/scan-replay"
"$tmp/scan-replay" "$@"
