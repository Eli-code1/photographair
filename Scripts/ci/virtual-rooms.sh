#!/bin/bash
set -euo pipefail
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ] || [ -z "$1" ]; then
    echo "Usage: $0 OUTPUT_DIRECTORY [--render|--all]" >&2
    exit 2
fi
case "${2:-}" in ""|--render|--all) ;; *) echo "Unknown replay option" >&2; exit 2 ;; esac
root="$(cd "$(dirname "$0")/../.." && pwd)"
app="$root/IndoorAirMapper/RoomScanning"
src="$root/Scripts/ScanReplay/VirtualRooms"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
# Use the app's capture types and conversions without the iOS-only live coach and model loaders.
awk '/^\/\/ MARK: - the live coach/{found=1;exit} {print} END{if(!found) exit 1;print "#endif"}' "$app/RGBScanProcessing.swift" > "$tmp/Capture.swift"
xcrun swiftc -swift-version 5 -O -whole-module-optimization -D DEBUG "$app/RGBRoomFit.swift" "$app/RGBFurniture.swift" \
  "$tmp/Capture.swift" "$src"/*.swift -o "$tmp/rooms"
"$tmp/rooms" "$@"
if [ "${2:-}" != --render ]; then python3 "$src/check.py" "$1"; fi
