import AppKit
import MapKit
import WebKit

final class Pin: MKPointAnnotation {
    let kind: String
    let index: Int
    init(_ p: CLLocationCoordinate2D, kind: String, index: Int = 0) {
        self.kind = kind; self.index = index
        super.init(); coordinate = p
        title = kind == "waypoint" ? "Waypoint \(index + 1)" : kind == "pending" ? "Selected location" : "Simulated position"
    }
}

final class LocsimWindow: NSObject, NSApplicationDelegate, WKScriptMessageHandler, WKNavigationDelegate, MKMapViewDelegate, NSGestureRecognizerDelegate, NSWindowDelegate {
    var window: NSWindow!
    let map = MKMapView()
    var web: WKWebView!
    var route: MKPolyline?
    var position: Pin?
    var accuracy: MKCircle?
    var pending: Pin?
    var waypoints: [Pin] = []
    var live = false
    var searches: [Int: MKLocalSearch] = [:]
    var backend: Process?
    var targetDevice = ""
    var macBusy = false
    var walkthroughOpen = false
    var quitApproved = false
    var reminderMenuItem: NSMenuItem?
    var macPage: URL { Bundle.main.resourceURL!.appendingPathComponent("mac-controls.html") }
    let origin = "http://127.0.0.1:5055"

    func applicationDidFinishLaunching(_ notification: Notification) {
        let config = WKWebViewConfiguration()
        config.userContentController.add(self, name: "mapBridge")
        web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        let split = NSSplitView(); split.wantsLayer = true; split.isVertical = true; split.dividerStyle = .thin
        split.addArrangedSubview(web)
        let mapContainer = NSView(); mapContainer.wantsLayer = true; map.wantsLayer = true; split.addArrangedSubview(mapContainer)
        map.translatesAutoresizingMaskIntoConstraints = false
        mapContainer.addSubview(map)
        NSLayoutConstraint.activate([map.leadingAnchor.constraint(equalTo: mapContainer.leadingAnchor), map.trailingAnchor.constraint(equalTo: mapContainer.trailingAnchor), map.topAnchor.constraint(equalTo: mapContainer.topAnchor), map.bottomAnchor.constraint(equalTo: mapContainer.bottomAnchor), web.widthAnchor.constraint(greaterThanOrEqualToConstant: 340), web.widthAnchor.constraint(lessThanOrEqualToConstant: 450)])
        map.delegate = self; map.showsZoomControls = true; map.showsCompass = true; map.showsScale = true
        map.isRotateEnabled = true; map.isPitchEnabled = true
        map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat)
        map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 37.3541, longitude: -121.9552), latitudinalMeters: 10000, longitudinalMeters: 10000), animated: false)
        let click = NSClickGestureRecognizer(target: self, action: #selector(clicked(_:))); click.delegate = self; map.addGestureRecognizer(click)
        let styles = NSSegmentedControl(labels: ["Explore", "Dark", "Satellite", "Hybrid"], trackingMode: .selectOne, target: self, action: #selector(styleChanged(_:)))
        styles.selectedSegment = 0; styles.translatesAutoresizingMaskIntoConstraints = false
        mapContainer.addSubview(styles)
        NSLayoutConstraint.activate([styles.topAnchor.constraint(equalTo: mapContainer.topAnchor, constant: 16), styles.centerXAnchor.constraint(equalTo: mapContainer.centerXAnchor)])
        window = NSWindow(contentRect: NSRect(x: 0,y: 0,width: 1240,height: 820), styleMask: [.titled,.closable,.miniaturizable,.resizable], backing: .buffered, defer: false)
        window.title = "LocSim V1 — Apple Maps"; window.minSize = NSSize(width: 900,height: 600)
        window.delegate = self; window.contentView = split; window.appearance = NSAppearance(named: .darkAqua)
        split.setPosition(360, ofDividerAt: 0)
        window.center(); window.makeKeyAndOrderFront(nil)
        DispatchQueue.main.async {
            if !UserDefaults.standard.bool(forKey: "walkthroughSeenV1") { self.showWalkthrough() }
            self.chooseDevice()
        }
        NSApp.activate(ignoringOtherApps: true)
        let menu = NSMenu(); let item = NSMenuItem(); menu.addItem(item)
        let appMenu = NSMenu(); appMenu.addItem(withTitle: "Change device…", action: #selector(chooseDevice), keyEquivalent: "d"); appMenu.addItem(withTitle: "Quit LocSim V1", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"); item.submenu = appMenu
        let editItem = NSMenuItem(); menu.addItem(editItem); let edit = NSMenu(title: "Edit"); editItem.submenu = edit
        for (title, selector, key) in [("Cut", "cut:", "x"),("Copy","copy:","c"),("Paste","paste:","v"),("Select All","selectAll:","a")] {
            edit.addItem(withTitle: title, action: Selector(selector), keyEquivalent: key)
        }
        let reminder = NSMenuItem(title: "Remind me to end the simulation", action: #selector(toggleReminder(_:)), keyEquivalent: "")
        reminder.target = self; reminder.state = reminderEnabled ? .on : .off
        appMenu.insertItem(reminder, at: 1); reminderMenuItem = reminder
        let helpItem = NSMenuItem(); menu.addItem(helpItem)
        let help = NSMenu(title: "Help"); helpItem.submenu = help
        let walkthrough = NSMenuItem(title: "Show walkthrough…", action: #selector(showWalkthrough), keyEquivalent: "")
        walkthrough.target = self; help.addItem(walkthrough)
        NSApp.mainMenu = menu
    }
    @objc func showWalkthrough() {
        guard !macBusy, !walkthroughOpen else { NSSound.beep(); return }
        walkthroughOpen = true
        defer { walkthroughOpen = false }
        let steps: [(String, String, String)] = [
            ("Welcome to Locsim", "Locsim is a free app for simulating a location on your MacBook or iPhone. Start by choosing a device. You can switch later using Change device.\n\nThis quick tour only explains the controls. It won’t start a simulation or change your location.", "location.circle"),
            ("Choose a place — try SJSU", "Search for San José State University (SJSU), then select its Apple Maps result. You can also click a point on the map.\n\nThe selected pin is a preview. Your device stays at its current location until you use Teleport. You can choose any place when you’re ready.", "map"),
            ("Teleport your chosen device", "MacBook: select Teleport MacBook and approve the administrator prompt. Save your work and restart the Mac normally to apply the location.\n\niPhone: connect and unlock your phone, tap Trust if asked, enable Developer Mode, and follow the device setup prompts until the developer service is ready. Then use Teleport here.", "arrow.up.forward.circle"),
            ("Check the result", "For our SJSU example, open Maps on the device and use its current-location button. Check whether it shows the campus.\n\nFind My may take several minutes to update. Check the device pin and its timestamp from another device. A preview pin in Locsim does not confirm that the simulation worked.\n\niPhone mode also includes routes and movement controls.", "checkmark.circle"),
            ("Finish by restoring real location", "Use Restore real location when you’re finished.\n\nMacBook: after the settings are restored, restart the Mac, reopen Locsim, and choose Verify restore after restart. Check Maps and Find My again.\n\niPhone: use Restore real location and check the phone’s Maps app.\n\nKeep Remind me to end the simulation enabled if you want a warning before closing. Closing Locsim alone does not confirm that real location is restored.", "arrow.counterclockwise.circle")
        ]
        var index = 0
        while true {
            let step = steps[index]
            let alert = NSAlert()
            alert.messageText = "\(index + 1) of \(steps.count) · \(step.0)"
            alert.informativeText = step.1
            alert.icon = NSImage(systemSymbolName: step.2, accessibilityDescription: nil)
            alert.addButton(withTitle: index == steps.count - 1 ? "Get started" : "Next")
            alert.addButton(withTitle: "Back")
            alert.addButton(withTitle: "Skip")
            alert.buttons[1].isEnabled = index > 0
            let answer = alert.runModal()
            if answer == .alertThirdButtonReturn || (answer == .alertFirstButtonReturn && index == steps.count - 1) {
                UserDefaults.standard.set(true, forKey: "walkthroughSeenV1")
                return
            }
            if answer == .alertSecondButtonReturn { index = max(0, index - 1) }
            else { index = min(steps.count - 1, index + 1) }
        }
    }
    var reminderEnabled: Bool {
        UserDefaults.standard.object(forKey: "endSimulationReminder") as? Bool ?? true
    }
    @objc func toggleReminder(_ sender: NSMenuItem) { setReminder(!reminderEnabled) }
    func setReminder(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: "endSimulationReminder")
        reminderMenuItem?.state = enabled ? .on : .off
        send("reminderSetting", [enabled])
    }
    func confirmClosing() -> Bool {
        guard !macBusy else { NSSound.beep(); return false }
        let macPending = UserDefaults.standard.bool(forKey: "macNeedsRecovery")
        let phonePending = live || UserDefaults.standard.bool(forKey: "iphoneNeedsRecovery")
        guard reminderEnabled, !quitApproved, macPending || phonePending else { return true }
        let alert = NSAlert()
        alert.messageText = "Don’t forget to end the simulation"
        alert.informativeText = macPending
            ? "A MacBook simulation or restore check may still be pending. Closing Locsim does not restore your location. Use Restore real location, restart your Mac, then verify restore after restart."
            : "Your iPhone simulation may still be active. Closing Locsim does not confirm your real location is restored. Use Restore real location and check the phone before you finish."
        alert.addButton(withTitle: "Keep Locsim open")
        alert.addButton(withTitle: "Quit anyway")
        quitApproved = alert.runModal() == .alertSecondButtonReturn
        return quitApproved
    }
    @objc func chooseDevice() {
        guard !macBusy else { return }
        let alert = NSAlert()
        alert.messageText = "Which device do you want to use?"
        alert.informativeText = "Choose this MacBook or your iPhone. You can change devices from the Locsim menu."
        alert.addButton(withTitle: "MacBook"); alert.addButton(withTitle: "iPhone"); alert.addButton(withTitle: "Cancel")
        let answer = alert.runModal()
        guard answer != .alertThirdButtonReturn else { return }
        targetDevice = answer == .alertFirstButtonReturn ? "mac" : "iphone"
        window.title = targetDevice == "mac" ? "Locsim — MacBook" : "Locsim — iPhone"
        map.removeAnnotations(map.annotations); map.removeOverlays(map.overlays)
        pending = nil; position = nil; accuracy = nil; route = nil; waypoints = []
        if targetDevice == "mac" { web.loadFileURL(macPage, allowingReadAccessTo: macPage.deletingLastPathComponent()) }
        else { loadSidebar(attempt: 0) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if targetDevice == "mac" {
            var status = UserDefaults.standard.string(forKey: "macLastAction") ?? "Ready. Choose a location to begin."
            if reminderEnabled && UserDefaults.standard.bool(forKey: "macNeedsRecovery") { status += "\nRemember to finish restoring and verify after restarting." }
            send("macStatus", [status, false]); send("reminderSetting", [reminderEnabled])
        }
    }
    func shellQuote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'" }
    func appleQuote(_ value: String) -> String {
        "\"" + value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }
    func macAction(_ action: String, point: CLLocationCoordinate2D?) {
        guard !macBusy, ["teleport", "restore", "verify"].contains(action), action != "teleport" || point != nil else { return }
        let alert = NSAlert()
        alert.messageText = action == "teleport" ? "Teleport this MacBook?" : action == "restore" ? "Restore this MacBook’s real location?" : "Verify restore after restarting?"
        if action == "teleport", let point {
            alert.informativeText = String(format: "Save %.5f, %.5f as this Mac’s simulated location. Restart your Mac manually afterward to apply it. Restoring also requires a restart. Find My updates can lag. No automatic restore timer runs.", point.latitude, point.longitude)
        } else if action == "restore" {
            alert.informativeText = "Restore and check the original settings. Save your work and restart the Mac afterward, then use Verify restore after restart."
        } else { alert.informativeText = "Check that you restarted and the original settings still match. The recovery backup is cleared only after this check succeeds." }
        alert.addButton(withTitle: "Continue"); alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        macBusy = true; send("macStatus", ["Checking MacBook settings…", true])
        let helper = Bundle.main.resourceURL!.appendingPathComponent("MacSupport/control.py").path
        var arguments = ["/usr/bin/python3", "-B", helper, action]
        if action == "teleport", let point { arguments += ["--latitude", String(point.latitude), "--longitude", String(point.longitude)] }
        let command = arguments.map(shellQuote).joined(separator: " ")
        let script = "do shell script " + appleQuote(command + " 2>&1; exit 0") + " with administrator privileges"
        DispatchQueue.global(qos: .userInitiated).async {
            let process = Process(); let pipe = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); process.arguments = ["-e", script]
            process.standardOutput = pipe; process.standardError = pipe
            var message = "Could not run the Mac location helper. Original recovery backup has been retained if present."
            var success = false
            var recoveryPending: Bool?
            do {
                try process.run()
                let data = pipe.fileHandleForReading.readDataToEndOfFile(); process.waitUntilExit()
                let output = String(data: data, encoding: .utf8) ?? ""
                if let row = output.split(separator: "\n").last, let json = String(row).data(using: .utf8), let result = try? JSONSerialization.jsonObject(with: json) as? [String: Any] {
                    message = result["message"] as? String ?? message; success = result["ok"] as? Bool ?? false; recoveryPending = result["needsRecovery"] as? Bool
                } else if output.contains("-128") { message = "Administrator approval cancelled. No location action was run." }
            } catch { }
            let finalMessage = message; let succeeded = success; let pendingRecovery = recoveryPending
            DispatchQueue.main.async {
                self.macBusy = false
                if let pendingRecovery { UserDefaults.standard.set(pendingRecovery, forKey: "macNeedsRecovery") }
                self.quitApproved = false
                if succeeded { UserDefaults.standard.set(finalMessage, forKey: "macLastAction") }
                self.send("macStatus", [finalMessage, false])
            }
        }
    }
    func loadSidebar(attempt: Int) {
        URLSession.shared.dataTask(with: URL(string: origin + "/state")!) { [weak self] _, response, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if (response as? HTTPURLResponse)?.statusCode == 200 {
                    self.web.load(URLRequest(url: URL(string: self.origin + "/static/native-controls.html")!))
                } else if attempt < 30 {
                    if attempt == 0 { self.startBackend() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.loadSidebar(attempt: attempt + 1) }
                } else {
                    self.web.loadHTMLString("<html><body style='background:#181b21;color:white;font:16px system-ui;padding:24px'><h2>Backend unavailable</h2><p>Run setup.command in the Locsim folder, then reopen this window.</p></body></html>", baseURL: nil)
                }
            }
        }.resume()
    }
    func startBackend() {
        let bundled = Bundle.main.resourceURL!.appendingPathComponent("Backend")
        let development = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let root = FileManager.default.fileExists(atPath: bundled.appendingPathComponent("app.py").path) ? bundled : development
        for path in [root.appendingPathComponent(".venv/bin/python").path, NSHomeDirectory() + "/venv/bin/python", "/usr/bin/python3"] {
            let probe = Process(); probe.executableURL = URL(fileURLWithPath: path); probe.arguments = ["-c", "import flask"]
            probe.standardOutput = FileHandle.nullDevice; probe.standardError = FileHandle.nullDevice
            do { try probe.run(); probe.waitUntilExit(); guard probe.terminationStatus == 0 else { continue } } catch { continue }
            let process = Process(); process.executableURL = URL(fileURLWithPath: path)
            process.arguments = [root.appendingPathComponent("app.py").path, "--server-only"]
            var environment = ProcessInfo.processInfo.environment
            environment["PYTHONDONTWRITEBYTECODE"] = "1"
            environment["LOCSIM_REPORT_DIR"] = NSHomeDirectory() + "/Documents/Locsim Reports"
            process.environment = environment
            let log = FileManager.default.temporaryDirectory.appendingPathComponent("Locsim-V1-server.log")
            FileManager.default.createFile(atPath: log.path, contents: nil)
            let output = try? FileHandle(forWritingTo: log)
            process.standardOutput = output ?? FileHandle.nullDevice; process.standardError = output ?? FileHandle.nullDevice
            do { try process.run(); backend = process } catch { }
            return
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        return confirmClosing()
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        return confirmClosing() ? .terminateNow : .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func send(_ function: String, _ args: [Any]) {
        guard JSONSerialization.isValidJSONObject(args), let data = try? JSONSerialization.data(withJSONObject: args), let json = String(data: data, encoding: .utf8) else { return }
        web.evaluateJavaScript("window.\(function)?.(...\(json))", completionHandler: nil)
    }
    func coordinate(_ value: Any?) -> CLLocationCoordinate2D? {
        guard let p = value as? [Double], p.count == 2, p.allSatisfy(\.isFinite), (-90...90).contains(p[0]), (-180...180).contains(p[1]) else { return nil }
        return CLLocationCoordinate2D(latitude: p[0], longitude: p[1])
    }
    func coordinates(_ value: Any?) -> [CLLocationCoordinate2D] { (value as? [[Double]] ?? []).compactMap { coordinate($0) } }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let url = message.frameInfo.request.url
        let trusted = targetDevice == "mac" ? url?.standardizedFileURL == macPage.standardizedFileURL : url?.host == "127.0.0.1" && url?.port == 5055
        guard message.frameInfo.isMainFrame, trusted,
              let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "choose": chooseDevice()
        case "reminder":
            if let enabled = body["enabled"] as? Bool { setReminder(enabled) }
        case "macAction":
            guard targetDevice == "mac", let action = body["action"] as? String else { return }
            macAction(action, point: coordinate(body["p"]))
        case "fly":
            if let p = coordinate(body["p"]) {
                let z = min(max(body["z"] as? Double ?? 14, 1), 20)
                map.setRegion(MKCoordinateRegion(center: p, span: MKCoordinateSpan(latitudeDelta: 360/pow(2,z), longitudeDelta: 360/pow(2,z))), animated: true)
            }
        case "fit":
            let points = coordinates(body["points"])
            guard !points.isEmpty else { return }
            var rect = MKMapRect.null
            for p in points { let point = MKMapPoint(p); rect = rect.union(MKMapRect(x: point.x,y: point.y,width: 10,height: 10)) }
            map.setVisibleMapRect(rect, edgePadding: NSEdgeInsets(top: 60,left: 50,bottom: 50,right: 50), animated: true)
        case "line":
            if let route { map.removeOverlay(route); self.route = nil }
            let points = coordinates(body["points"])
            if points.count > 1 { let route = MKPolyline(coordinates: points, count: points.count); self.route = route; map.addOverlay(route) }
        case "waypoints":
            map.removeAnnotations(waypoints)
            waypoints = coordinates(body["points"]).enumerated().map { Pin($0.element, kind: "waypoint", index: $0.offset) }
            map.addAnnotations(waypoints)
        case "pending":
            if let p = coordinate(body["p"]) {
                if let pending { pending.coordinate = p } else { let pin = Pin(p,kind: "pending"); pending = pin; map.addAnnotation(pin) }
            }
        case "position":
            live = body["live"] as? Bool ?? false
            if targetDevice == "iphone" {
                if live { UserDefaults.standard.set(true, forKey: "iphoneNeedsRecovery"); quitApproved = false }
                else if coordinate(body["p"]) == nil { UserDefaults.standard.set(false, forKey: "iphoneNeedsRecovery") }
            }
            if let p = coordinate(body["p"]) {
                if let position { position.coordinate = p } else { let pin = Pin(p,kind: "position"); position = pin; map.addAnnotation(pin) }
                if let position, let view = map.view(for: position) as? MKMarkerAnnotationView { view.markerTintColor = live ? .systemBlue : .systemGray }
                if let accuracy { map.removeOverlay(accuracy) }
                let circle = MKCircle(center: p,radius: 12); accuracy = circle; map.addOverlay(circle)
            } else {
                if let position { map.removeAnnotation(position); self.position = nil }
                if let accuracy { map.removeOverlay(accuracy); self.accuracy = nil }
            }
        case "search":
            guard let id = body["id"] as? Int, let query = body["query"] as? String, !query.isEmpty else { return }
            let request = MKLocalSearch.Request(); request.naturalLanguageQuery = query; request.region = map.region
            let search = MKLocalSearch(request: request); searches[id] = search
            search.start { [weak self] response, error in
                DispatchQueue.main.async {
                    guard let self else { return }; self.searches[id] = nil
                    let rows: [[String: Any]] = (response?.mapItems.prefix(5) ?? []).map { item in
                        ["display_name": [item.name,item.placemark.title].compactMap{$0}.joined(separator: " · "), "lat": item.placemark.coordinate.latitude,"lon": item.placemark.coordinate.longitude]
                    }
                    self.send("nativeSearchReply", [id,rows,error == nil ? NSNull() : "Apple Maps search unavailable. Try again."])
                }
            }
        default: break
        }
    }
    @objc func clicked(_ gesture: NSClickGestureRecognizer) {
        let point = gesture.location(in: map)
        var view = map.hitTest(point)
        while let current = view { if current is MKAnnotationView { return }; view = current.superview }
        let p = map.convert(point, toCoordinateFrom: map)
        send("nativeMapClicked", [p.latitude,p.longitude])
    }
    @objc func styleChanged(_ sender: NSSegmentedControl) {
        switch sender.selectedSegment {
        case 1:
            map.preferredConfiguration = MKStandardMapConfiguration(emphasisStyle: .muted); map.appearance = NSAppearance(named: .darkAqua)
        case 2: map.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
        case 3: map.preferredConfiguration = MKHybridMapConfiguration(elevationStyle: .flat)
        default: map.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat); map.appearance = NSAppearance(named: .darkAqua)
        }
    }
    func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
        send("nativeCenterChanged",[map.centerCoordinate.latitude,map.centerCoordinate.longitude])
    }
    func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
        guard let pin = annotation as? Pin else { return nil }
        let view = MKMarkerAnnotationView(annotation: pin, reuseIdentifier: nil)
        view.isDraggable = pin.kind == "waypoint"
        view.canShowCallout = false
        view.markerTintColor = pin.kind == "pending" ? .systemOrange : pin.kind == "position" && !live ? .systemGray : .systemBlue
        view.glyphText = pin.kind == "waypoint" ? String(pin.index + 1) : nil
        return view
    }
    func mapView(_ mapView: MKMapView, annotationView view: MKAnnotationView, didChange newState: MKAnnotationView.DragState, fromOldState oldState: MKAnnotationView.DragState) {
        if newState == .ending, let pin = view.annotation as? Pin, pin.kind == "waypoint" {
            send("nativeWaypointDragged",[pin.index,pin.coordinate.latitude,pin.coordinate.longitude]); view.dragState = .none
        } else if newState == .canceling { view.dragState = .none }
    }
    func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
        if let line = overlay as? MKPolyline { let renderer = MKPolylineRenderer(polyline: line); renderer.strokeColor = .systemBlue; renderer.lineWidth = 4; return renderer }
        if let circle = overlay as? MKCircle { let renderer = MKCircleRenderer(circle: circle); renderer.fillColor = NSColor.systemBlue.withAlphaComponent(0.12); return renderer }
        return MKOverlayRenderer(overlay: overlay)
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        let allowed = targetDevice == "mac" ? url?.standardizedFileURL == macPage.standardizedFileURL : url?.host == "127.0.0.1" && url?.port == 5055
        decisionHandler(allowed ? .allow : .cancel)
    }
}
@main enum Main {
    static func main() {
        let app = NSApplication.shared; app.setActivationPolicy(.regular)
        let delegate = LocsimWindow(); app.delegate = delegate
        app.run(); withExtendedLifetime(delegate) {}
    }
}
