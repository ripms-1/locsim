#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/module-cache .build/Modules
export CLANG_MODULE_CACHE_PATH="${CLANG_MODULE_CACHE_PATH:-$PWD/.build/module-cache}"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
if printf 'import XCTest\n' | swiftc -typecheck - >/dev/null 2>&1; then
  swift test --package-path Core --scratch-path "$PWD/.build/core" --disable-sandbox --cache-path "$PWD/.build/swiftpm-cache"
else
  echo "XCTest is unavailable; running standalone session regression checks."
fi
swiftc -parse-as-library Core/Sources/LocsimCore/*.swift scripts/CoreChecks.swift -o .build/core-checks
.build/core-checks
swiftc -parse-as-library -emit-module -module-name LocsimCore Core/Sources/LocsimCore/*.swift -emit-module-path .build/Modules/LocsimCore.swiftmodule
swiftc -typecheck -import-objc-header Bridge/include/LocsimBridge.h -I .build/Modules App/DeviceBridge.swift App/PairingVault.swift
swiftc -frontend -parse App/*.swift
if command -v cargo >/dev/null; then
  CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$PWD/Bridge/build/target}" cargo test --locked --manifest-path Bridge/Cargo.toml
else
  echo "Rust bridge tests skipped: install Rust to run them."
fi
python3 -m unittest discover -s scripts -p 'test_*.py'
plutil -lint Config/Info.plist Locsim.xcodeproj/project.pbxproj
bash -n scripts/build-bridge.sh
