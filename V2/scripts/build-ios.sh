#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
scripts/build-bridge.sh
mkdir -p .build/module-cache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
xcodebuild -project Locsim.xcodeproj -scheme Locsim \
  -destination 'generic/platform=iOS' \
  -derivedDataPath "$PWD/.build/ios" \
  -clonedSourcePackagesDirPath "$PWD/.build/packages" \
  -packageCachePath "$PWD/.build/package-cache" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
printf '\nUnsigned app: %s\nSign with your own team in Xcode before installing.\n' "$PWD/.build/ios/Build/Products/Debug-iphoneos/Locsim.app"
