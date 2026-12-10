# LocSim

A free location simulation app for MacBook and iPhone, with native Apple Maps, teleport and restore controls, and a skippable first-use walkthrough.

## Start with the native Mac app

Install full Xcode and Python 3, then run `setup.command` to install the Python dependencies. Run `bash native/build.sh` to build the native desktop app, then open `native/build/Locsim V1.app`. On first launch, follow or skip the walkthrough and choose MacBook or iPhone. Use Help → Show walkthrough to replay the intro.

MacBook teleport and restore each require administrator approval and a normal manual Mac restart. Verify restore after restarting. Find My cloud updates can lag. No automatic restore timer runs. MacBook support uses private preferences and is experimental.

The standalone iPhone app source and its build instructions are in [V2](V2/README.md). Choose your own signing team in Xcode; this repository does not include signing credentials or device pairing records. Cellular behavior remains experimental.

## Legacy launcher setup

1. Run `setup.command` once. It creates `.venv` beside the app and installs the pinned dependencies in `requirements.txt`.
2. Connect and unlock your iPhone, trust the Mac, and enable Developer Mode under Settings > Privacy & Security.
3. Open `launch.command`. It asks for administrator access only if it needs to start the tunnel service. An existing service is reused. On exit it stops only the tunnel process it started.

Python 3 and internet access are required for installation. Maps, place searches, and road snapping also require internet access. Searches go to Nominatim; road-snapping coordinates go to routing.openstreetmap.de. An unavailable routing service produces an explicitly labeled straight-line preview.

## Use

- **Teleport:** select a point or search for a place, then choose Teleport here.
- **Route:** click the map or select search results to add stops. Drag numbered markers to move stops. Choose travel mode and speed, then Preview route. Review the path, distance, duration and any routing warning before Play preview.
- Editing movement settings or stops invalidates the preview. Preview and playback use the exact same generated track; previews expire after 30 minutes.
- **Advanced movement settings:** configure jitter, holding drift, and variable speed/stops. Travel mode determines road-routing profile independently from speed.
- **Library:** load saved places, saved routes and recent routes. Saved routes preserve travel mode and drift.
- **Restore real location:** requests that the phone clear simulation. A failure stays visible; check the phone before assuming restoration succeeded.

The blue marker is the generated simulated position, not telemetry from the phone. Tunnel availability, device detection, Developer Mode and playback status are displayed separately. A running playback process does not prove the phone or an app accepted the location.

Tracks have a maximum of 20,000 moving samples (about 5½ hours); longer tracks are rejected before playback rather than jumping to the destination. Holding lasts 30 minutes. Pause also holds for 30 minutes. Road distances and durations appear after preview, and durations include generated stops. Menu bar saved routes start immediately, without an interactive preview.

Saved data is stored in `~/.locsim/`. Tester reports are written to `reports/`. Temporary playback GPX files are removed on completion, replacement or normal exit. Abrupt power loss or forced termination can leave a temporary file.

## Validation

Run `.venv/bin/python -m unittest discover -s . -p 'test_*.py'` for backend regression checks. These mock device operations. Verify actual playback, restore, Developer Mode detection and disconnect recovery with an iPhone. The device monitor runs only when the app is launched, not when imported by tests.

The pinned pymobiledevice3 command structure follows its [official tunnel guide](https://github.com/doronz88/pymobiledevice3/blob/master/docs/guides/ios17-tunnels.md). Update dependencies deliberately and recheck physical-device behavior.

## Native Apple Maps window (V1)

V1 now opens a native macOS MapKit map beside the existing controls. The iPhone V2 project is unchanged. Search uses MKLocalSearch; map selection, numbered/draggable waypoints, route polylines, simulated-position markers, zoom, rotation, scale, and Explore/Dark/Satellite/Hybrid styles are bridged to the same V1 controls. Teleport, route preview/playback, speed/movement settings, jitter/drift, pause/resume/seek, saved places/routes/recent history, scenarios, log annotations/export, Developer Mode help, restore and menu-bar actions retain the existing Python endpoints and storage.

Open `native/build/Locsim V1.app`, run `window.py`, or use the existing menu-bar launcher. The native app reuses a running backend; if none is available it starts `app.py --server-only` using a local Python environment with Flask. The backend remains available after closing the view, allowing the menu-bar workflow and reopening the window. No location action is performed merely by opening the UI. The browser URL remains a compatibility fallback with the previous web map.

Build with `native/build.sh` (full Xcode/Command Line Tools with macOS Swift SDK required). The generated `static/native-controls.html` comes from `page.html` via `native/make_controls.py`, preserving a single controls implementation. No MapKit JS key or paid map subscription is required for this native view.

Validation: native Swift build and ad-hoc signing succeeded; nine backend regression tests and two native-sidebar checks passed. Generated JavaScript was syntax-checked with JavaScriptCore. Apple search, adding a route waypoint, mode/style controls and backend idle state were checked in the native window. The user confirmed map rendering; the capture tool displays the Metal map area as gray. Automated coordinate clicks were unavailable in that tool, so map-click/drag behavior and actual phone playback still need hands-on verification. No test simulation was started.

### MacBook mode

On launch choose MacBook or iPhone; Change device is also available in the app menu. MacBook mode uses the native Apple map/search and includes Teleport MacBook, Restore real location, and Verify restore after restart. Each Mac action requests administrator approval through macOS. Teleport and restore save/read back preferences; activation requires a normal manual Mac restart each way. Find My cloud updates can lag. No automatic restore timer is installed. The last-action text is an instruction, not live location telemetry.

The original six preferences remain in the root-only `/var/db/mac-location-lab` backup through teleport and restore; the post-restart restore check clears that backup only after the boot changes and values match. Mac mode does not restart protected Apple services or modify SIP. It uses private preferences, so compatibility is experimental. The iPhone workflow is unchanged.

The optional “Remind me to end the simulation” setting is on by default, available in the app menu and MacBook sidebar. It warns before quitting when Locsim has observed active iPhone playback or the Mac helper reports a recovery session. It does not automatically restore location or schedule a timed notification. Mac reminders remain pending through restore until post-restart verification clears the recovery session.

First launch includes a five-step introductory walkthrough using SJSU only as an example. Next/Back navigate the steps, Skip dismisses the tour, and Help → Show walkthrough reopens it. The tour does not start simulations, request administrator access, or create a location shortcut. Completion and skipping are remembered.
