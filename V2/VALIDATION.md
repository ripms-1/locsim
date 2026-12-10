# Validation status — November 16, 2026

## Build verified

The complete physical-iPhone application compiled and linked successfully using Xcode 26.3 (17C529), the iOS 26.2 SDK and a minimum deployment target of iOS 17.0. The actual intended test device remains iPhone 17 Pro Max running iOS 27.0.1. Lowering the minimum target does not establish developer-service compatibility on that phone.

- The Rust bridge was cross-compiled in release mode for aarch64-apple-ios. Its archive is present at Bridge/build/ios/liblocsim_bridge.a.
- All native SwiftUI, MapKit, Keychain and bridge wrapper sources were compiled for arm64 iOS.
- Xcode linked and produced an unsigned Locsim.app. The build ended with BUILD SUCCEEDED.
- The core now uses a native Xcode static-library target, avoiding package-manifest execution during app builds. Its standalone Swift package remains for tests.

## Regression checks passed

- Eight compiled Swift core checks: invalid coordinates, pairing format validation, disconnected operations, set/restore transitions, failed set, failed clear, concurrent/interrupted operations and outstanding restoration requirements.
- Three Rust bridge tests: coordinate validation, owned error handling and malformed pairing rejected before network access.
- Two pairing-export integration tests: private permissions/no credential output/refusal to overwrite; refusal to export a USB pairing record.
- Native wrapper and Keychain type checks, Swift parsing, plist/project validation and shell syntax checks.

Total: 13 regression checks. The standalone runner was used for Swift core checks; XCTest was not used for this run.

## Still unverified

- Signing, installation, launch and native screen rendering on the iPhone.
- Any real pairing, developer-image mounting, location set/clear or disconnect operation on a phone. Tests do not change the user's location.
- iOS 27.0.1 developer-service compatibility, Find My/Life360 behavior, background/locked-screen persistence, cellular operation, reboot recovery and VPN compatibility.

The command-line device discovery tool timed out initializing CoreDeviceService in this environment, so no claim is made about whether the phone is connected.

## Next step

Open Locsim.xcodeproj in Xcode. Select the Locsim app target, enable automatic signing and choose your own team. Connect and unlock the iPhone, choose it as the run destination, and Run. No certificate, account login or device signing setting has been changed automatically.

Xcode is currently at ~/Downloads/Xcode.app. Build scripts can locate it there without changing the system-wide Command Line Tools selection. The prebuilt bridge allows an Xcode build without reinstalling Rust. Rebuilding the bridge requires Rust; the temporary compiler used here remains in this chat's work directory.


## Update: remote-pairing port discovery

V2 2.0.1 build 2 was compiled, signed using the existing signing setup and installed successfully as an upgrade on the connected iPhone. Installation lookup confirmed the new version and build. User signing settings were preserved.

The Mac authenticated a Bonjour service on port 55579 using this iPhone's existing pairing record. The fixed 49152 endpoint did not match the currently advertised service. This does not establish that LocalDevVPN forwards the new port successfully on-device.

Added main-run-loop Bonjour discovery limited to this phone's own interface addresses, NSBonjourServices declaration, a manual port override, endpoint/source display and actionable errors. Twelve Swift core checks and two pairing-export tests passed, including four new endpoint checks. The Rust bridge was unchanged; its tests were not rerun during this update. Signed iPhone build succeeded. On-phone connection and location changes still await user verification.


## Restore fix (2.0.2 build 3)

The library's stop selector requested and awaited a DVT method reply, while the current pymobiledevice3 implementation treats `stopLocationSimulation` as one-way. The bridge now sends the selector without requesting a reply and retains the channel. The native app verifies a fresh non-simulated Core Location sample before clearing its persistent restoration-needed flag. The developer service remains ready after verification. Failures keep recovery unconfirmed, and failed sends reconnect/retry once.

Release arm64 bridge and signed iPhone app builds succeeded. Fourteen Swift core checks, three Rust checks and two pairing-export tests passed (19 total). Updated checks cover pending restoration, keeping the connection open, blocked sets during restoration, cached/simulated/unknown-source rejection, failed verification and late confirmations. On-phone recovery still needs user verification; no test location was set automatically because prior user tests triggered home automations.


## Cellular test flow — November 17, 2026

V2 2.1.0 build 4 adds a guided offline-to-cellular startup, interface-specific path monitoring, last-successful endpoint fallback, retained-session refresh verification, loss-of-proof handling and cancellation through the existing Restore flow. Core code prevents the guide from advancing on an unknown network, cellular-active offline step, Wi-Fi during verification, or missing verification phase. Network status alone is never treated as a successful location RPC.

Signed arm64 iPhone build succeeded. Twenty Swift core checks, three unchanged-bridge Rust checks and two exporter checks passed (25 total). New checks cover handoff ordering, network changes, offline versus cellular status, stale endpoint preference and failed heartbeats. The retained-session check requires one connection and three refreshes of the same coordinate, with no reconnect during verification.

This is an unverified device experiment, not a claim that cellular operation is working on iOS 27.0.1. No location was set automatically during host checks. Physical testing must exercise both Airplane Mode transitions, actual cellular responses, Maps behavior and Restore. Background reliability remains limited by iOS execution policy.

Installation lookup confirmed Locsim 2.1.0 build 4 on the connected iPhone, and the developer image was reported mounted. No simulation or radio change was started automatically; the guided hardware test awaits the user.
