#!/bin/bash
# Source this file. Prefer an explicit selection or active full Xcode, then known app locations.
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  for LOCSIM_XCODE_PATH in /Applications/Xcode.app/Contents/Developer "$HOME/Downloads/Xcode.app/Contents/Developer"; do
    if [[ -d "$LOCSIM_XCODE_PATH/Platforms/iPhoneOS.platform" ]]; then
      export DEVELOPER_DIR="$LOCSIM_XCODE_PATH"
      break
    fi
  done
  unset LOCSIM_XCODE_PATH
fi
if ! xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
  echo "Full Xcode with the iOS SDK was not found. Set DEVELOPER_DIR to Xcode.app/Contents/Developer." >&2
  return 1 2>/dev/null || exit 1
fi
