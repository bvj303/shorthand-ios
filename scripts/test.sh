#!/usr/bin/env bash
# Runs the unit tests on a simulator.
# Usage: scripts/test.sh [simulator name or UDID]   (default: iPhone Duo)
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
sim="${1:-iPhone Duo}"
[[ "$sim" =~ ^[0-9A-F-]{36}$ ]] && dest="id=$sim" || dest="platform=iOS Simulator,name=$sim"
mkdir -p build
xcodegen generate -q
# Collecting diagnostics after a failed test can stall xcodebuild for minutes.
if xcodebuild test -project Shorthand.xcodeproj -scheme Shorthand -destination "$dest" \
  -derivedDataPath build/dd -collect-test-diagnostics never > build/test.log 2>&1; then status=0; else status=$?; fi
grep -E '^✘|^↳|error:|Test run with|TEST (FAILED|SUCCEEDED)' build/test.log || tail -20 build/test.log
exit "$status"
