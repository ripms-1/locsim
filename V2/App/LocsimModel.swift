import SwiftUI
import MapKit
import LocsimCore
import UIKit

@MainActor
final class LocsimModel: ObservableObject {
    @Published var state: SessionState = .disconnected
    @Published var message = "Import pairing, enable LocalDevVPN, then connect."
    @Published var busy = false
    @Published var cellularFlow = CellularHandoff()
    @Published var lastHeartbeat: Date?
    let network = NetworkStatus()
    private var cellularTarget: Coordinate?
    private var cellularEndpoint: PairingEndpoint?
    @Published var hasPairing = false
    @Published var latitude = ""
    @Published var longitude = ""
    @Published var query = ""
    @Published var pairingPort = UserDefaults.standard.string(forKey: "locsim.pairingPort") ?? ""
    @Published var connectionDetail = "Automatic port discovery"
    private let discovery = PairingDiscovery()
    private let locationVerifier = LocationVerifier()
    @Published var searchResults: [MKMapItem] = []
    @Published var selection: Coordinate?
    @Published var camera: MapCameraPosition = .automatic
    private let vault = PairingVault()
    private let session = DeviceSession(transport: DeviceBridge())
    private var hold: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var backgroundLease: UIBackgroundTaskIdentifier = .invalid
    private let defaults = UserDefaults.standard
    private let restoreKey = "locsim.restorationNeeded"
    var restorationNeeded: Bool { defaults.bool(forKey: restoreKey) }
    var canSet: Bool {
        guard !busy, !cellularFlow.locksControls, selection != nil else { return false }
        switch state { case .ready, .simulating: return true; default: return false }
    }
    init() {
        network.onChange = { [weak self] snapshot in
            guard let self else { return }
            self.cellularFlow.networkChanged(snapshot)
        }
        hasPairing = (try? vault.load()) != nil
        if restorationNeeded { message = "A previous simulation may remain. Connect and restore real location first." }
    }
    func select(_ coordinate: CLLocationCoordinate2D) {
        guard !cellularFlow.locksControls else { return }
        do {
            let value = try Coordinate(latitude: coordinate.latitude, longitude: coordinate.longitude)
            selection = value; latitude = String(value.latitude); longitude = String(value.longitude)
            camera = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 2000, longitudinalMeters: 2000))
        } catch { message = error.localizedDescription }
    }
    func selectCoordinates() {
        guard let lat = Double(latitude), let lon = Double(longitude) else { message = "Enter numeric coordinates."; return }
        select(CLLocationCoordinate2D(latitude: lat, longitude: lon))
    }
    func importPairing(_ url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 1_048_576 else { throw LocsimError.invalidPairing }
            try vault.save(Data(contentsOf: url))
            hasPairing = true; message = "Pairing stored securely on this iPhone."
        } catch { message = error.localizedDescription }
    }
    func connect() async {
        guard !busy, !cellularFlow.locksControls else { return }
        busy = true
        let previousHold = hold; hold = nil; previousHold?.cancel()
        await previousHold?.value
        defer { busy = false }
        do {
            guard let pairing = try vault.load() else { throw LocsimError.invalidPairing }
            message = "Discovering this iPhone’s remote pairing port…"
            let endpoint = try await resolveEndpoint()
            connectionDetail = "\(endpoint.source): \(endpoint.address)"
            message = "Connecting to developer services…"
            try await session.connect(pairing: pairing, endpoint: endpoint.address, restorationNeeded: restorationNeeded)
            defaults.set(Int(endpoint.port), forKey: "locsim.lastSuccessfulPort")
            state = await session.state
            message = restorationNeeded ? "Connected. Restore real location before continuing." : "Developer location channel ready."
        } catch {
            state = await session.state
            message = error.localizedDescription
            if message.contains("Cannot reach local VPN") {
                message += " Join Wi-Fi, reconnect LocalDevVPN, and allow Locsim Local Network access. Check the endpoint shown in Device setup; the pairing port may change on iOS 27."
            }
        }
    }
    func setLocation() async {
        guard canSet, let coordinate = selection else { return }
        busy = true
        let previousHold = hold; hold = nil; previousHold?.cancel()
        await previousHold?.value
        // Persist before crossing the bridge, because a failed reply can still mean
        // the phone received the override. Only a verified non-simulated fix resets this flag.
        defaults.set(true, forKey: restoreKey)
        do {
            try await session.set(coordinate)
            lastHeartbeat = Date()
            state = await session.state
            message = "Location command acknowledged. Check the receiving app separately."
            beginHold(coordinate)
        } catch { state = await session.state; message = error.localizedDescription }
        busy = false
    }
    private func beginHold(_ coordinate: Coordinate) {
        hold = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(5)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                do {
                    try await self.session.refresh()
                    self.lastHeartbeat = Date()
                }
                catch {
                    guard !Task.isCancelled else { return }
                    self.state = await self.session.state
                    if self.cellularFlow.stage != .idle { self.cellularFlow.fail("The device stopped responding. Restore real location before restarting cellular setup.") }
                    self.message = error.localizedDescription
                    return
                }
            }
        }
    }
    func restore() async {
        guard !busy else { return }
        busy = true
        defaults.set(true, forKey: restoreKey)
        cellularFlow.reset(); lastHeartbeat = nil
        let previousHold = hold; hold = nil; previousHold?.cancel()
        // Wait for any in-flight keepalive before clearing the same DTX channel.
        await previousHold?.value
        defer { busy = false }
        do {
            message = "Stopping simulation…"
            do {
                try await session.restore()
            } catch {
                message = "Reconnecting to send the restore request…"
                guard let pairing = try vault.load() else { throw LocsimError.invalidPairing }
                let endpoint = try await resolveEndpoint()
                try await session.connect(pairing: pairing, endpoint: endpoint.address, restorationNeeded: true)
                try await session.restore()
            }
            state = await session.state
            message = "Stop request sent. Waiting for a fresh non-simulated location…"
            let outcome = await locationVerifier.verify()
            switch outcome {
            case .verified:
                await session.finishRestore(verified: true)
                state = await session.state
                if state == .ready {
                    defaults.set(false, forKey: restoreKey)
                    selection = nil
                    message = "Real location resumed: a fresh non-simulated fix was received. Developer service remains ready."
                } else { message = "Location recovery was interrupted. Retry Restore real location." }
            case .denied:
                await session.finishRestore(verified: false)
                message = "Stop request sent, but verification needs Location access. Allow While Using the App in iPhone Settings > Locsim > Location, then retry Restore."
            case .timedOut, .unavailable:
                await session.finishRestore(verified: false)
                message = "Stop request sent, but a fresh non-simulated fix could not be confirmed. Keep Locsim open near a window or outdoors, then retry Restore."
            }
            state = await session.state
        } catch { state = await session.state; message = error.localizedDescription }
    }
    func search() {
        searchTask?.cancel()
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { searchResults = []; return }
        searchTask = Task {
            do {
                let request = MKLocalSearch.Request(); request.naturalLanguageQuery = text
                let response = try await MKLocalSearch(request: request).start()
                guard !Task.isCancelled else { return }
                searchResults = response.mapItems
                if searchResults.isEmpty { message = "No places found." }
            } catch { if !Task.isCancelled { message = "Place search unavailable. You can still enter coordinates." } }
        }
    }
    func sceneChanged(_ phase: ScenePhase) {
        if phase == .background, backgroundLease == .invalid, case .simulating = state {
            // This is a finite grace period, not a claim of indefinite background execution.
            backgroundLease = UIApplication.shared.beginBackgroundTask(withName: "Locsim session") { [weak self] in
                Task { @MainActor in await self?.backgroundExpired() }
            }
            message = "Background persistence is experimental. iOS may suspend this session."
        } else if phase == .active, backgroundLease != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundLease); backgroundLease = .invalid
        }
    }
    private func backgroundExpired() async {
        if backgroundLease != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundLease); backgroundLease = .invalid
        }
        let previousHold = hold; hold = nil; previousHold?.cancel()
        await previousHold?.value
        await session.markInterrupted()
        state = await session.state
        if cellularFlow.stage != .idle { cellularFlow.fail("iOS ended background execution. Restore real location, then restart cellular setup.") }
        message = "iOS ended background execution. Location is unconfirmed; reconnect and restore."
        if backgroundLease != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundLease); backgroundLease = .invalid
        }
    }
    var stateLabel: String {
        switch state {
        case .disconnected: return "Disconnected"
        case .ready: return "Developer service ready"
        case .simulating: return "Simulation command active"
        case .restoring: return "Restoring — waiting for GPS"
        case .uncertain: return "Location unconfirmed — restore required"
        }
    }
}

extension LocsimModel {
    private func resolveEndpoint() async throws -> PairingEndpoint {
        defaults.set(pairingPort, forKey: "locsim.pairingPort")
        let ports = pairingPort.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? await discovery.discover() : []
        let saved = UInt16(exactly: defaults.integer(forKey: "locsim.lastSuccessfulPort"))
        return try PairingEndpoint.choose(override: pairingPort, discovered: ports, lastSuccessful: saved)
    }
    func prepareCellular() async {
        guard !busy, !restorationNeeded, let target = selection else {
            message = "Choose a test location and finish any pending restoration first."; return
        }
        busy = true
        defer { busy = false }
        do {
            try cellularFlow.begin(network.snapshot)
            guard (try vault.load()) != nil else { throw LocsimError.invalidPairing }
            cellularTarget = target
            message = "Saving the local endpoint before going offline…"
            let endpoint = try await resolveEndpoint()
            cellularEndpoint = endpoint
            guard network.snapshot.cellularOnly else { throw CellularHandoff.HandoffError.needCellular }
            connectionDetail = "Cellular preparation: \(endpoint.source), \(endpoint.address)"
            message = "Now follow step 1 in Cellular setup. Simulation has not started yet."
        } catch { cellularFlow.fail(error.localizedDescription); message = error.localizedDescription }
    }
    func startOfflineCellular() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try cellularFlow.startOffline(network.snapshot)
            guard let target = cellularTarget, let endpoint = cellularEndpoint,
                  let pairing = try vault.load() else { throw LocsimError.invalidPairing }
            message = "Opening the local developer session while offline…"
            try await session.connect(pairing: pairing, endpoint: endpoint.address, restorationNeeded: false)
            defaults.set(Int(endpoint.port), forKey: "locsim.lastSuccessfulPort")
            defaults.set(true, forKey: restoreKey)
            try await session.set(target)
            state = await session.state; lastHeartbeat = Date()
            try cellularFlow.connectedOffline()
            beginHold(target)
            message = "Selected location started offline. Turn Airplane Mode OFF, keep Wi-Fi OFF, and follow step 2."
        } catch {
            state = await session.state
            cellularFlow.fail(error.localizedDescription)
            message = "Cellular startup could not complete: \(error.localizedDescription). Turn Airplane Mode off to restore mobile data. If the endpoint is refused offline, this workaround is not working on this phone yet."
        }
    }
    func verifyCellular() async {
        guard !busy else { return }
        busy = true
        let previousHold = hold; hold = nil; previousHold?.cancel()
        await previousHold?.value
        defer { busy = false }
        do {
            try cellularFlow.startVerification(network.snapshot)
            message = "Checking the same developer session after mobile data returned…"
            // Both requests go through the existing session. No reconnect or fresh
            // tunnel can silently turn this into a false handoff success.
            try await session.refresh()
            lastHeartbeat = Date()
            try await Task.sleep(for: .seconds(2))
            guard network.snapshot.cellularOnly else { throw CellularHandoff.HandoffError.needCellular }
            try await session.refresh()
            lastHeartbeat = Date()
            try cellularFlow.verified(network.snapshot)
            state = await session.state
            if let target = cellularTarget { beginHold(target) }
            message = "The same location session answered twice with mobile data available and no Wi-Fi connection. Verify Maps separately; background persistence remains experimental."
        } catch {
            await session.markInterrupted()
            state = await session.state
            cellularFlow.fail("Cellular handoff was not verified: \(error.localizedDescription)")
            message = "Cellular handoff failed verification. Use Restore real location. If the channel was lost, Wi-Fi may be required to reconnect and restore."
        }
    }
    func cancelCellular() async {
        guard !busy else { return }
        if restorationNeeded {
            await restore()
        } else {
            cellularFlow.reset()
            message = "Setup cancelled. If Airplane Mode is on, turn it off to restore mobile data."
        }
    }
}
