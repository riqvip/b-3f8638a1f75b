#!/bin/bash
# Builds an unsigned arm64 Release IPA for sideloading, then verifies the package.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcodebuild -version | tee build/toolchain.txt
xcrun --sdk iphoneos --show-sdk-version | tee -a build/toolchain.txt
swift --version | tee -a build/toolchain.txt
if ! command -v xcodegen >/dev/null; then brew install xcodegen; fi
xcodegen generate
# The version carries the CI run number too: SideStore offers an update only when it rises.
xcodebuild -project Resonance.xcodeproj -scheme Resonance -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' -derivedDataPath build/device \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CURRENT_PROJECT_VERSION="${BUILD_NUMBER:-1}" MARKETING_VERSION="1.0.${BUILD_NUMBER:-1}" build > build/device-build.log 2>&1 || {
    echo "::group::Compiler errors"
    grep -E "^/.*: (error|fatal error): " build/device-build.log | sort -u | while IFS= read -r line; do
      file=$(echo "$line" | cut -d: -f1 | sed "s|$PWD/||"); row=$(echo "$line" | cut -d: -f2); message=$(echo "$line" | cut -d: -f4- | sed 's/^ error: //')
      echo "::error file=$file,line=$row::$message"
      echo "$line"
    done || true
    grep -E "(^| )error: |^ld: |Command .* failed" build/device-build.log | sort -u | head -n 60 || true
    echo "::endgroup::"
    tail -n 60 build/device-build.log; exit 1;
  }
grep -E ": warning: " build/device-build.log | grep -v "appintentsmetadataprocessor" | sort -u | head -n 60 || true
mkdir -p build/package/Payload
ditto build/device/Build/Products/Release-iphoneos/Resonance.app build/package/Payload/Resonance.app
(cd build/package && /usr/bin/zip -qry ../Resonance.ipa Payload)
python3 scripts/verify_ipa.py build/Resonance.ipa
(cd build && shasum -a 256 Resonance.ipa) | tee build/SHA256SUMS
[ -f INSTALL.md ] && cp INSTALL.md build/INSTALL.md || true
