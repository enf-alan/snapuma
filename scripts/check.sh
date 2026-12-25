#!/bin/bash
# Builds the app and the tests once, then runs the tests. Prints only what matters.
set -o pipefail
cd "$(dirname "$0")/.."
flags=()
# Without full Xcode, SwiftPM does not find the test macros by itself.
plugins="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
[ -d "$plugins" ] && flags=(-Xswiftc -plugin-path -Xswiftc "$plugins")
log=$(mktemp)
if ! swift build --build-tests "${flags[@]}" >"$log" 2>&1; then
  sed $'s/\x1b\[[0-9;]*m//g' "$log" | grep -E "^/.*error:" | sed "s#$PWD/##" | sort -u | cut -c1-240 | head -40; exit 1
fi
swift test --skip-build "${flags[@]}" 2>&1 | grep -E '✘|error|Test run|recorded' | head -40
