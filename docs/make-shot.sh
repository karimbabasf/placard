#!/bin/sh
# Renders docs/map.png with the app's own map view and sample sessions.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d)
cp docs/shot.swift "$T/main.swift"
swiftc -swift-version 5 -target arm64-apple-macos14.0 "$T/main.swift" $(ls Sources/*.swift | grep -v main.swift) -o "$T/shot"
"$T/shot" docs/map.png "$@"
