# Locsim V2 — native iPhone prototype

## Fixed project requirements

- Free app: no subscriptions, paid feature gates, required paid backend or paid map keys.
- Target device: iPhone 17 Pro Max running iOS 27.0.1.
- Developer Mode and one-time Mac pairing/setup are acceptable.
- Goal: operate on the iPhone without a Mac during use, including testing the location received by other apps.
- Find My, Life360, lock-screen persistence and cellular operation are acceptance tests, not established compatibility claims.

V1's Python application remains separate. V2 is a native SwiftUI/MapKit app backed by a Rust developer-service bridge. There is no Mac server or Python process in the iPhone runtime. It currently requires a separate LocalDevVPN-compatible local tunnel app, so it is not yet a single-app installation.

## Implemented first milestone

- Native map selection, coordinate entry and MapKit place search.
- RPPairing plist import with Ed25519 key consistency validation; credentials stay in this device's Keychain and are excluded from backups/sync.
- Raw RPPairing verification, TLS-PSK developer tunnel, software TCP adapter, RSD discovery, DVT location channel, set and clear commands.
- All blocking native calls run on a serial background queue. A dedicated Rust session owns the tunnel, its runtime and the location channel.
- Five-second holding refresh while execution is available; finite background grace with explicit unconfirmed status when iOS ends it.
- A restoration-needed flag is persisted before set. Only a fresh, explicitly non-simulated location after the stop request removes it, including after app relaunch.
- Timeouts invalidate the connection; failures never claim the real location was restored.

Routes, GPX playback, favorites, on-device developer-image mounting, native pairing, and reliable long-running background execution are not implemented in this first milestone. Start by validating fixed-location set/restore on hardware.

## Build

Full Xcode and Rust are required. The project now has an iOS 17 minimum deployment target because its current APIs are available there; the intended test phone still runs iOS 27.0.1. Xcode 26.3 with its iOS 26.2 SDK successfully compiled and linked the unsigned app on this Mac. Command Line Tools alone cannot build an iPhone app. No Apple account credentials are stored in this project.

1. Install Xcode and select its Command Line Tools under Xcode > Settings > Locations. Build scripts also detect Xcode in Applications or Downloads without changing your system selection. Install Rust from its official https://rustup.rs installer if needed.
2. A prebuilt arm64 bridge is already present at `Bridge/build/ios/liblocsim_bridge.a` on this Mac, so you can open the project directly. To rebuild it, run `scripts/build-bridge.sh` from this folder. The dependency is pinned to idevice commit `89702099f4d7552f704f93b4526756abda319ceb` and transitive versions are recorded in `Bridge/Cargo.lock`.
3. Open `Locsim.xcodeproj`. Select your own signing team under Signing & Capabilities, and use a unique bundle identifier if required. Select your connected iPhone and Run.
4. Installation signing/renewal restrictions are separate from Locsim's free pricing. This project does not assume a paid developer membership or promise unrestricted distribution.

Run `scripts/build-ios.sh` to build an unsigned device app, or build and sign in Xcode. The Xcode project uses a native static-library target for LocsimCore, so app builds do not need Swift package resolution. The standalone Core Swift package remains available for tests.

The project is checked in; `python3 scripts/generate_project.py` regenerates it without XcodeGen or Homebrew. The bridge build targets physical arm64 iPhones only. Simulator execution is not configured.

## Pairing and device preparation

1. Connect and unlock your iPhone, trust the Mac and enable Developer Mode.
2. Using your existing pymobiledevice3 environment, run `python -m pymobiledevice3 remote pair` and follow any device pairing prompts. It writes a `remote_*.plist` record in its pairing cache. Do not use the standard USB lockdown record.
3. Run `python -m pymobiledevice3 mounter auto-mount` to mount the personalized developer image. This may require internet access and the tunnel used by V1. After a phone reboot, mounting from the Mac may be necessary again; fully on-device mounting is future work.
4. Export the specific record using the same Mac/Python environment:
   `python scripts/export_pairing.py /path/to/remote_DEVICE.plist /path/to/Locsim.mobiledevicepairing`
   The exporter writes with mode 0600 and refuses to replace an existing file. It never prints key material. The exported record uses the original host identifier, not the device UDID.
5. Transfer the export directly to your iPhone and import it into Locsim. Remove the transfer copy after import. A pairing record grants developer access; never commit it or share it publicly.
6. Install and enable a compatible LocalDevVPN tunnel. The prototype connects through `10.7.0.1`, discovering this iPhone’s `_remotepairing._tcp` port through Bonjour. If discovery is unavailable, it labels the 49152 fallback. A verified manual port can be entered in Device setup. iOS 27 can advertise a different port, which may change after a restart. Discovery filters service addresses to this phone’s own interfaces. Allow the app's local-network prompt, connect, select a point, and set it.

MapKit searches contact Apple. Pairing data and location commands go through the local developer tunnel. There is no Locsim account, analytics service or cloud backend.

## Hardware acceptance sequence

1. With Xcode's own location simulation disabled, connect Locsim and set a test coordinate.
2. Disconnect the USB cable and stop any Mac tunnel. Confirm the phone app can still set a second coordinate.
3. Inspect a receiving app and, separately, the location seen by a second device. A DVT acknowledgement does not prove either service published the coordinate.
4. Try switching apps, locking for 1, 5 and 15 minutes, Wi-Fi/cellular transitions, VPN interruption, force quit and reboot. Record when overrides disappear or become stale. Background persistence is currently experimental and may stop after iOS's finite grace period.
5. Restore from Locsim and confirm the receiving app reacquires real location. Interrupt the tunnel while restoring; Locsim must retain the unconfirmed warning and allow reconnect/restore.
6. Verify after relaunch that any outstanding restoration-needed flag remains visible.

## Tests and boundaries

`scripts/check.sh` runs portable Swift session tests, Rust bridge tests when available, project/plist validation and shell parsing. A passing host test does not establish iOS SDK compilation, successful signing or device compatibility. See `VALIDATION.md` for the checks actually performed in this environment.

Architecture: `Core/` owns input validation and session transitions; `App/DeviceBridge.swift` isolates C calls; `App/PairingVault.swift` owns Keychain storage; `App/LocsimModel.swift` owns UI orchestration and lifecycle; `Bridge/` owns developer-service protocol integration.

The bridge uses the MIT-licensed [idevice library](https://github.com/jkcoxson/idevice); its license is preserved in `Vendor/idevice-LICENSE.txt`. This implementation does not copy Waypoint or Roam Control code. Before redistribution, include notices for transitive dependencies as well.


## Restore behavior (2.0.2)

Restore cancels and drains location holding before sending the one-way DVT `stopLocationSimulation` command. It does not wait for a nonexistent method reply or immediately disconnect the developer channel. A failed send reconnects and retries once. Locsim then requests While Using location permission and waits up to 45 seconds for a new Core Location sample explicitly marked as non-simulated. Checks remain on-device and no actual coordinates are logged or sent to a Locsim server.

While verifying, the app shows Restoring — waiting for GPS. On verification, the developer service remains ready and the selected simulation pin is removed. Cached/simulated samples, missing source information, denied permission and timeouts do not clear the restoration-needed flag. Keep Locsim open during verification. A fresh non-simulated report is evidence from Core Location, not independent proof of physical position or third-party app refresh.


## Experimental cellular startup (2.1.0)

This flow implements an offline-to-cellular experiment without requiring Wi-Fi during startup. It is not yet verified on the user's iPhone 17 Pro Max / iOS 27.0.1. A passing build or available cellular interface does not prove the developer channel survives.

Before starting, restore any previous simulation, choose an intentional test location, turn Wi-Fi off in Settings, ensure mobile data is available, and connect LocalDevVPN. Tap Prepare cellular start. The app caches the discovered/manual/last-successful port before the offline step.

Follow the in-app prompts: turn Airplane Mode ON while Wi-Fi remains off, return to Locsim and tap Start selected location while offline. This explicit button opens the local developer session and starts the selected override. If it succeeds, turn Airplane Mode OFF, keep Wi-Fi off and LocalDevVPN connected, wait for mobile data to return, then tap Verify on mobile data.

Verification sends two acknowledged location refresh requests, two seconds apart, through the existing session. It does not reconnect. Cellular availability without Wi-Fi is required before and after those requests. Only then does the guide display Cellular session verified. Actual Maps/Find My/Life360 behavior still requires separate testing. Loss of the cell path or a return to Wi-Fi removes the cellular-only claim; failed device responses leave the session unconfirmed. Cancel after an override uses the existing Restore flow.

Radio changes remain manual; Locsim does not use private APIs to toggle Airplane Mode, Wi-Fi, VPN profiles or cellular data. Startup briefly interrupts calls/data. Keep the app open through the test. The finite background grace period still applies; indefinite background operation is not solved here. If the offline tunnel is refused or cellular closes the existing tunnel, the app reports failure rather than claiming this device supports the workaround.

This implementation was written from the published retained-session workflow description, not copied from another app's source. Protocol integration continues to use the MIT-licensed idevice library. No paid backend, paid feature, analytics or remote relay was added.
