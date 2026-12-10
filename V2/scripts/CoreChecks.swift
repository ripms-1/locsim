// Standalone regression runner for Command Line Tools installations without XCTest.
import Foundation

struct CheckFailure: Error { let message: String }
func require(_ value: Bool, _ message: String) throws {
    if !value { throw CheckFailure(message: message) }
}
actor CheckTransport: DeviceTransport {
    enum Failure: Error { case device }
    var failSet = false, failClear = false, clearCount = 0, disconnectCount = 0, connectCount = 0
    var sentCoordinates: [Coordinate] = []
    var gated = false, started = false
    var gate: CheckedContinuation<Void, Never>?
    func connect(pairing: Data, endpoint: String) async throws { connectCount += 1 }
    func set(_ coordinate: Coordinate) async throws {
        if gated { await withCheckedContinuation { gate = $0; started = true } }
        if failSet { throw Failure.device }
        sentCoordinates.append(coordinate)
    }
    func clear() async throws { if failClear { throw Failure.device }; clearCount += 1 }
    func disconnect() async { disconnectCount += 1 }
    func fail(set: Bool = false, clear: Bool = false) { failSet = set; failClear = clear }
    func enableGate() { gated = true }
    func release() { gate?.resume(); gate = nil }
}
@main struct CoreChecks {
    static func main() async throws {
        var passed = 0
        let record = try PropertyListSerialization.data(fromPropertyList: ["private_key": Data(repeating: 1, count: 32), "public_key": Data(repeating: 2, count: 32), "identifier": "test"], format: .xml, options: 0)
        let point = try Coordinate(latitude: 37, longitude: -122)
        for pair in [(Double.nan, 0.0), (0.0, Double.infinity), (91.0, 0.0), (0.0, 181.0)] {
            do { _ = try Coordinate(latitude: pair.0, longitude: pair.1); throw CheckFailure(message: "Invalid coordinate accepted") }
            catch is LocsimError {}
        }
        passed += 1
        try PairingRecord.validate(record)
        let usb = try PropertyListSerialization.data(fromPropertyList: ["HostID": "USB"], format: .binary, options: 0)
        do { try PairingRecord.validate(usb); throw CheckFailure(message: "USB record accepted") }
        catch is LocsimError {}
        passed += 1
        let transport = CheckTransport(), session = DeviceSession(transport: CheckTransport())
        do { try await session.set(point); throw CheckFailure(message: "Set without connection accepted") }
        catch LocsimError.notConnected {}
        passed += 1
        let actual = DeviceSession(transport: transport)
        try await actual.connect(pairing: record, endpoint: "test", restorationNeeded: false)
        try await actual.set(point)
        try require(await actual.state == .simulating(point), "Set state incorrect")
        try await actual.restore()
        try require(await actual.state == .restoring, "Restore must wait for location verification")
        try require(await transport.clearCount == 1, "Restore skipped clear")
        try require(await transport.disconnectCount == 1, "Restore disconnected the active service")
        do { try await actual.set(point); throw CheckFailure(message: "Set allowed while restoring") }
        catch LocsimError.restoreRequired {}
        await actual.finishRestore(verified: true)
        try require(await actual.state == .ready, "Verified restore should retain a ready service")
        passed += 1
        try await actual.connect(pairing: record, endpoint: "test", restorationNeeded: false)
        await transport.fail(set: true)
        do { try await actual.set(point); throw CheckFailure(message: "Set failure swallowed") }
        catch CheckTransport.Failure.device {}
        try require(await actual.state == .uncertain, "Set failure reported as safe")
        passed += 1
        await transport.fail(clear: true)
        do { try await actual.restore(); throw CheckFailure(message: "Restore failure swallowed") }
        catch CheckTransport.Failure.device {}
        try require(await actual.state == .uncertain, "Failed clear reported as restored")
        passed += 1
        let gated = CheckTransport()
        let live = DeviceSession(transport: gated)
        try await live.connect(pairing: record, endpoint: "test", restorationNeeded: false)
        await gated.enableGate()
        let request = Task { try await live.set(point) }
        for _ in 0..<10_000 {
            if await gated.started { break }
            await Task.yield()
        }
        try require(await gated.started, "Gate did not start")
        do { try await live.restore(); throw CheckFailure(message: "Concurrent restore accepted") }
        catch LocsimError.busy {}
        await live.markInterrupted()
        await gated.release()
        try await request.value
        try require(await live.state == .uncertain, "Late reply cleared interruption")
        passed += 1
        let recovering = DeviceSession(transport: CheckTransport())
        try await recovering.connect(pairing: record, endpoint: "test", restorationNeeded: true)
        do { try await recovering.set(point); throw CheckFailure(message: "Outstanding restore requirement ignored") }
        catch LocsimError.restoreRequired {}
        passed += 1
        let automatic = try PairingEndpoint.choose(override: "", discovered: [55579, 55579])
        try require(automatic.port == 55579 && automatic.source == "Bonjour", "Discovered port not used")
        passed += 1
        let manual = try PairingEndpoint.choose(override: " 54321 ", discovered: [55579])
        try require(manual.address == "10.7.0.1:54321" && manual.source == "Manual", "Manual port not respected")
        passed += 1
        for invalid in ["0", "65536", "invalid"] {
            do { _ = try PairingEndpoint.choose(override: invalid, discovered: []); throw CheckFailure(message: "Invalid port accepted") }
            catch PairingEndpoint.SelectionError.invalidPort {}
        }
        passed += 1
        do { _ = try PairingEndpoint.choose(override: "", discovered: [55579, 55580]); throw CheckFailure(message: "Ambiguous discovery accepted") }
        catch PairingEndpoint.SelectionError.ambiguous {}
        let fallback = try PairingEndpoint.choose(override: "", discovered: [])
        try require(fallback.port == 49152 && fallback.source.contains("Fallback"), "Fallback was not labeled")
        passed += 1
        let verificationStart = Date()
        try require(RestoreVerification.accepts(sampleTime: verificationStart.addingTimeInterval(1), requestedAt: verificationStart, accuracy: 10, simulated: false), "Fresh real fix rejected")
        try require(!RestoreVerification.accepts(sampleTime: verificationStart.addingTimeInterval(-1), requestedAt: verificationStart, accuracy: 10, simulated: false), "Cached location confirmed restoration")
        try require(!RestoreVerification.accepts(sampleTime: verificationStart, requestedAt: verificationStart, accuracy: 10, simulated: true), "Simulated location confirmed restoration")
        try require(!RestoreVerification.accepts(sampleTime: verificationStart, requestedAt: verificationStart, accuracy: 10, simulated: nil), "Missing source confirmed restoration")
        try require(!RestoreVerification.accepts(sampleTime: verificationStart, requestedAt: verificationStart, accuracy: -1, simulated: false), "Invalid fix confirmed restoration")
        passed += 1
        let pending = DeviceSession(transport: CheckTransport())
        try await pending.connect(pairing: record, endpoint: "test", restorationNeeded: true)
        try await pending.restore()
        await pending.finishRestore(verified: false)
        try require(await pending.state == .uncertain, "Unconfirmed recovery was reported as ready")
        await pending.finishRestore(verified: true)
        try require(await pending.state == .uncertain, "Late verification cleared an uncertain state")
        passed += 1
        let mobile = NetworkSnapshot(wifi: false, cellular: true)
        let offline = NetworkSnapshot(wifi: false, cellular: false)
        let wifi = NetworkSnapshot(wifi: true, cellular: true)
        var handoff = CellularHandoff()
        do { try handoff.begin(wifi); throw CheckFailure(message: "Cellular setup accepted Wi-Fi") }
        catch CellularHandoff.HandoffError.needCellular {}
        do { try handoff.begin(NetworkSnapshot(wifi: false, cellular: true, observed: false)); throw CheckFailure(message: "Unknown network accepted") }
        catch CellularHandoff.HandoffError.needCellular {}
        passed += 1
        try handoff.begin(mobile)
        do { try handoff.startOffline(mobile); throw CheckFailure(message: "Offline connection started with cellular active") }
        catch CellularHandoff.HandoffError.needOffline {}
        try require(handoff.stage == .waitingForOffline, "Wrong step consumed the offline transition")
        try handoff.startOffline(offline)
        try handoff.connectedOffline()
        try require(handoff.stage == .waitingForCellular, "Offline session incorrectly declared cellular success")
        passed += 1
        do { try handoff.startVerification(offline); throw CheckFailure(message: "Verification accepted offline state") }
        catch CellularHandoff.HandoffError.needCellular {}
        try handoff.startVerification(mobile)
        do { try handoff.verified(wifi); throw CheckFailure(message: "Wi-Fi return falsely confirmed cellular") }
        catch CellularHandoff.HandoffError.needCellular {}
        try require(handoff.stage == .waitingForCellular, "Network change did not invalidate verification")
        passed += 1
        try handoff.startVerification(mobile)
        try handoff.verified(mobile)
        try require(handoff.stage == .active, "Acknowledged cellular stage missing")
        handoff.networkChanged(wifi)
        try require(handoff.stage == .waitingForCellular, "Cellular claim survived Wi-Fi reconnect")
        handoff.fail("Device response failed")
        try require(handoff.stage == .failed("Device response failed"), "Lost session not reported")
        handoff.reset()
        try require(handoff.stage == .idle, "Cancelled setup retained a success claim")
        passed += 1
        let retainedTransport = CheckTransport()
        let retainedSession = DeviceSession(transport: retainedTransport)
        try await retainedSession.connect(pairing: record, endpoint: "test", restorationNeeded: false)
        try await retainedSession.set(point)
        try await retainedSession.refresh()
        try await retainedSession.refresh()
        try require(await retainedTransport.connectCount == 1, "Handoff verification reconnected instead of reusing the session")
        try require(await retainedTransport.sentCoordinates == [point, point, point], "Heartbeat changed the selected point")
        await retainedTransport.fail(set: true)
        do { try await retainedSession.refresh(); throw CheckFailure(message: "Heartbeat failure was swallowed") }
        catch CheckTransport.Failure.device {}
        try require(await retainedSession.state == .uncertain, "Failed retained session stayed confirmed")
        passed += 1
        let savedEndpoint = try PairingEndpoint.choose(override: "", discovered: [], lastSuccessful: 55579)
        try require(savedEndpoint.port == 55579 && savedEndpoint.source.contains("successful"), "Offline preparation lost the saved endpoint")
        let rediscovered = try PairingEndpoint.choose(override: "", discovered: [54321], lastSuccessful: 55579)
        try require(rediscovered.port == 54321, "Stale endpoint overrode fresh discovery")
        passed += 1
        print("PASS: \(passed) Swift core regression checks")
    }
}
