#!/bin/sh
# tests/run.sh           every suite
# tests/run.sh map       one suite: map, sessions, grouping or namer
# Each suite builds with every source but the app entry point.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d)
for t in ${1:-map sessions grouping namer}; do
  cp "tests/$t.swift" "$T/main.swift"
  swiftc -swift-version 5 -target arm64-apple-macos14.0 "$T/main.swift" $(ls Sources/*.swift | grep -v main.swift) -o "$T/$t"
  echo "== $t"
  "$T/$t"
done
