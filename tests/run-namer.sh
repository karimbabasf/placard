#!/bin/sh
# Namer reply and request test: builds every source but the app entry point with the test as main.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d)
cp tests/namer.swift "$T/main.swift"
swiftc -swift-version 5 -target arm64-apple-macos14.0 "$T/main.swift" $(ls Sources/*.swift | grep -v main.swift) -o "$T/namer"
"$T/namer"
