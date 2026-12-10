#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 native/make_controls.py
mkdir -p native/build/module-cache 'native/build/Locsim V1.app/Contents/MacOS'
if [[ -d "$HOME/Downloads/Xcode.app/Contents/Developer" ]]; then export DEVELOPER_DIR="$HOME/Downloads/Xcode.app/Contents/Developer"; fi
xcrun swiftc -parse-as-library -O -module-cache-path "$PWD/native/build/module-cache" native/LocsimMac.swift -o 'native/build/Locsim V1.app/Contents/MacOS/LocsimV1' -framework AppKit -framework MapKit -framework WebKit
python3 - <<'PY'
from pathlib import Path
import plistlib
p=Path('native/build/Locsim V1.app/Contents/Info.plist')
p.write_bytes(plistlib.dumps(dict(CFBundleExecutable='LocsimV1',CFBundleIdentifier='app.locsim.mac.v1',CFBundleName='Locsim V1',CFBundleDisplayName='Locsim V1',CFBundlePackageType='APPL',CFBundleVersion='1',CFBundleShortVersionString='1.1',NSHighResolutionCapable=True,NSAppTransportSecurity={'NSAllowsLocalNetworking':True})))
PY
mkdir -p 'native/build/Locsim V1.app/Contents/Resources/MacSupport'
cp native/mac-controls.html 'native/build/Locsim V1.app/Contents/Resources/'
cp native/mac_support/control.py native/mac_support/mac_location_lab.py native/mac_support/recover.py native/mac_support/LICENSE.txt 'native/build/Locsim V1.app/Contents/Resources/MacSupport/'
codesign --force --sign - 'native/build/Locsim V1.app'
