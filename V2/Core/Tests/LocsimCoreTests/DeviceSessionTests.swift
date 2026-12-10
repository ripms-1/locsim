import XCTest
@testable import LocsimCore

actor TestTransport: DeviceTransport {
    enum Failure: Error { case device }
    var failSet = false, failClear = false
    var coordinates: [Coordinate] = []
    var cleared = false
    func connect(pairing: Data, endpoint: String) async throws {}
    func set(_ coordinate: Coordinate) async throws {
        if failSet { throw Failure.device }; coordinates.append(coordinate)
    }
    func clear() async throws { if failClear { throw Failure.device }; cleared = true }
    func disconnect() async {}
    func fail(set: Bool = false, clear: Bool = false) { failSet = set; failClear = clear }
}
final class DeviceSessionTests: XCTestCase {
    func record() throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["private_key": Data(repeating: 1, count: 32), "public_key": Data(repeating: 2, count: 32), "identifier": "test"], format: .xml, options: 0)
    }
    func testRejectsInvalidCoordinates() {
        XCTAssertThrowsError(try Coordinate(latitude: .nan, longitude: 0))
        XCTAssertThrowsError(try Coordinate(latitude: 0, longitude: 181))
        XCTAssertNoThrow(try Coordinate(latitude: -90, longitude: 180))
    }
    func testRejectsUSBPairingRecord() throws {
        let data = try PropertyListSerialization.data(fromPropertyList: ["HostID": "usb-record"], format: .binary, options: 0)
        XCTAssertThrowsError(try PairingRecord.validate(data))
        XCTAssertNoThrow(try PairingRecord.validate(record()))
    }
    func testSetAndRestore() async throws {
        let transport = TestTransport()
        let actual = DeviceSession(transport: transport)
        try await actual.connect(pairing: record(), endpoint: "10.7.0.1:49152", restorationNeeded: false)
        let coordinate = try Coordinate(latitude: 37, longitude: -122)
        try await actual.set(coordinate)
        let active = await actual.state
        XCTAssertEqual(active, .simulating(coordinate))
        try await actual.restore()
        let pending = await actual.state, cleared = await transport.cleared
        XCTAssertEqual(pending, .restoring); XCTAssertTrue(cleared)
        await actual.finishRestore(verified: true)
        let restored = await actual.state
        XCTAssertEqual(restored, .ready)
    }
    func testFailedSetLeavesUncertainState() async throws {
        let transport = TestTransport(), coordinate = try Coordinate(latitude: 0, longitude: 0)
        let session = DeviceSession(transport: transport)
        try await session.connect(pairing: record(), endpoint: "10.7.0.1:49152", restorationNeeded: false)
        await transport.fail(set: true)
        do { try await session.set(coordinate); XCTFail("Expected failure") } catch {}
        let state = await session.state; XCTAssertEqual(state, .uncertain)
    }
    func testFailedRestoreNeverReportsSuccess() async throws {
        let transport = TestTransport()
        let actual = DeviceSession(transport: transport)
        try await actual.connect(pairing: record(), endpoint: "10.7.0.1:49152", restorationNeeded: true)
        await transport.fail(clear: true)
        do { try await actual.restore(); XCTFail("Expected failure") } catch {}
        let state = await actual.state; XCTAssertEqual(state, .uncertain)
    }
    func testInterruptedSessionRequiresRestore() async throws {
        let session = DeviceSession(transport: TestTransport())
        try await session.connect(pairing: record(), endpoint: "10.7.0.1:49152", restorationNeeded: false)
        let coordinate = try Coordinate(latitude: 0, longitude: 0)
        try await session.set(coordinate)
        await session.markInterrupted()
        do { try await session.set(coordinate); XCTFail("Expected restore requirement") }
        catch { XCTAssertEqual(error as? LocsimError, .restoreRequired) }
    }
}

actor GatedTransport: DeviceTransport {
    var pending: CheckedContinuation<Void, Never>?
    var started = false
    func connect(pairing: Data, endpoint: String) async throws {}
    func set(_ coordinate: Coordinate) async throws {
        await withCheckedContinuation { continuation in pending = continuation; started = true }
    }
    func clear() async throws {}
    func disconnect() async {}
    func release() { pending?.resume(); pending = nil }
}
extension DeviceSessionTests {
    func testConcurrentClearRejectedAndInterruptionSurvivesReply() async throws {
        let transport = GatedTransport(), coordinate = try Coordinate(latitude: 10, longitude: 20)
        let session = DeviceSession(transport: transport)
        try await session.connect(pairing: record(), endpoint: "10.7.0.1:49152", restorationNeeded: false)
        let setting = Task { try await session.set(coordinate) }
        for _ in 0..<1000 {
            if await transport.started { break }
            await Task.yield()
        }
        let started = await transport.started
        XCTAssertTrue(started)
        do { try await session.restore(); XCTFail("Concurrent operation should fail") }
        catch { XCTAssertEqual(error as? LocsimError, .busy) }
        await session.markInterrupted()
        await transport.release()
        try await setting.value
        let state = await session.state
        XCTAssertEqual(state, .uncertain)
    }
}
