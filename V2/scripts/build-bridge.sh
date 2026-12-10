#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/xcode-env.sh
command -v cargo >/dev/null || { echo "Install Rust from https://rustup.rs, then reopen Terminal."; exit 1; }
xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1 || { echo "Full Xcode with the iOS SDK is required. Select it in Xcode > Settings > Locations."; exit 1; }
rustup target add aarch64-apple-ios
export CARGO_TARGET_DIR="$PWD/Bridge/build/target"
export SDKROOT="$(xcrun --sdk iphoneos --show-sdk-path)"
export IPHONEOS_DEPLOYMENT_TARGET=17.0
cargo build --locked --manifest-path Bridge/Cargo.toml --release --target aarch64-apple-ios
mkdir -p Bridge/build/ios
cp "$CARGO_TARGET_DIR/aarch64-apple-ios/release/liblocsim_bridge.a" Bridge/build/ios/
echo "Bridge built. Open Locsim.xcodeproj, select your signing team and your iPhone, then Run."
