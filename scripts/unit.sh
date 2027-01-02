#!/bin/bash
# Runs the unit tests on the Mac itself (Mac Catalyst), without a simulator. The UI tests need one: test.sh.
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate --spec project.mac.yml
xcodebuild -project Resonance.xcodeproj -scheme Unit -configuration Debug \
  -destination 'platform=macOS,arch=arm64,variant=Mac Catalyst' -derivedDataPath build/mac \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 60 \
  test > build/unit.log 2>&1
status=$?
grep -E "Test Suite .* (passed|failed)|Executed [0-9]+ test|: error: |^\*\* " build/unit.log | sort -u | tail -n 80
[ $status -eq 0 ] || tail -n 60 build/unit.log
exit $status
