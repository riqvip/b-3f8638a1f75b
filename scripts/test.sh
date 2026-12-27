#!/bin/bash
# Runs unit and UI tests on an iPhone simulator, then exports every screenshot with a readable name.
set -uo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
command -v xcodegen >/dev/null || brew install xcodegen
xcodegen generate
device_id=$(xcrun simctl list devices available -j | python3 -c '
import json,sys
devices=[d for group in json.load(sys.stdin)["devices"].values() for d in group if d.get("isAvailable") and "iPhone" in d["name"]]
preferred=next((d for d in devices if d["name"]=="iPhone 17 Pro"), None) or next((d for d in devices if "Pro" in d["name"] and "Max" not in d["name"]), None) or next(iter(devices), None)
if not preferred: raise SystemExit("No available iPhone simulator")
print(preferred["udid"])
')
only=()
IFS=',' read -ra names <<< "${ONLY_TESTS:-}"
for name in ${names[@]+"${names[@]}"}; do
  name=$(echo "$name" | tr -d '[:space:]')
  case "$name" in
    "") ;;
    */*) only+=("-only-testing:$name") ;;
    *) only+=("-only-testing:ResonanceUITests/ScreenTests/$name") ;;
  esac
done
run_tests() {
  xcodebuild -project Resonance.xcodeproj -scheme Resonance -configuration Debug \
    -destination "platform=iOS Simulator,id=$device_id" -derivedDataPath build/simulator \
    -resultBundlePath build/Tests.xcresult -parallel-testing-enabled NO -collect-test-diagnostics never \
    ${only[@]+"${only[@]}"} CODE_SIGNING_ALLOWED=NO "$1" >> build/test.log 2>&1
}
: > build/test.log
# Built before the simulator starts: a booted one keeps GitHub's Macs so busy that compiling crawls.
run_tests build-for-testing
status=$?
rm -rf build/Tests.xcresult
if [ $status -eq 0 ]; then
  # Booted before the tests: a cold simulator can time out the first UI test's launch.
  xcrun simctl bootstatus "$device_id" -b > /dev/null || true
  run_tests test-without-building
  status=$?
fi
# The UI test runner sometimes stalls before any UI test runs ("never finished bootstrapping").
if [ $status -ne 0 ] && grep -q "never finished bootstrapping" build/test.log; then
  echo "The UI test runner didn't start; running the tests once more." | tee -a build/test.log
  rm -rf build/Tests-first.xcresult && mv build/Tests.xcresult build/Tests-first.xcresult
  run_tests test-without-building
  status=$?
fi
mkdir -p build/screenshots
if [ -d build/Tests.xcresult ]; then
  xcrun xcresulttool export attachments --path build/Tests.xcresult --output-path build/screenshots || true
fi
python3 - <<'PY'
import json, re, shutil
from pathlib import Path
folder = Path('build/screenshots')
named = folder / 'named'
named.mkdir(parents=True, exist_ok=True)
manifest = folder / 'manifest.json'
if manifest.exists():
    for test in json.loads(manifest.read_text()):
        for attachment in test.get('attachments', []):
            name = re.sub(r'_\d+_[0-9A-Fa-f-]{36}', '', attachment.get('suggestedHumanReadableName', ''))
            name = re.sub(r'[\\/:*?"<>|\r\n`]', '_', name)
            if name:
                shutil.copyfile(folder / attachment['exportedFileName'], named / name)
print('\n'.join(sorted(p.name for p in named.iterdir())))
PY
grep -E "Test Suite .* (passed|failed)|Executed [0-9]+ test|error:|failed \(" build/test.log | tail -n 40
if [ $status -ne 0 ]; then
  grep -E "^/.*: error: " build/test.log | sort -u | head -n 60
  tail -n 120 build/test.log
  exit $status
fi
