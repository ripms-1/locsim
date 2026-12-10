import Foundation

public protocol DeviceTransport: Sendable {
    func connect(pairing: Data, endpoint: String) async throws
    func set(_ coordinate: Coordinate) async throws
    func clear() async throws
    func disconnect() async
}

public enum SessionState: Equatable, Sendable {
    case disconnected, ready, simulating(Coordinate), restoring, uncertain
}

/// Serializes logical operations, including across actor suspension points.
/// Uncertain means a previous override may still exist; it never claims restoration.
public actor DeviceSession {
    private let transport: any DeviceTransport
    private var busy = false
    private var interruptionGeneration = 0
    public private(set) var state: SessionState = .disconnected
    public init(transport: any DeviceTransport) { self.transport = transport }

    public func connect(pairing: Data, endpoint: String, restorationNeeded: Bool) async throws {
        guard !busy else { throw LocsimError.busy }
        try PairingRecord.validate(pairing)
        if isSimulating || state == .restoring { throw LocsimError.restoreRequired }
        busy = true
        defer { busy = false }
        await transport.disconnect()
        do {
            try await transport.connect(pairing: pairing, endpoint: endpoint)
            state = restorationNeeded || state == .uncertain ? .uncertain : .ready
        } catch {
            state = restorationNeeded || state == .uncertain ? .uncertain : .disconnected
            throw error
        }
    }

    public func set(_ coordinate: Coordinate) async throws {
        guard !busy else { throw LocsimError.busy }
        guard state == .ready || isSimulating else {
            throw (state == .uncertain || state == .restoring) ? LocsimError.restoreRequired : LocsimError.notConnected
        }
        busy = true
        defer { busy = false }
        let generation = interruptionGeneration
        do {
            try await transport.set(coordinate)
            state = generation == interruptionGeneration ? .simulating(coordinate) : .uncertain
        }
        catch { state = .uncertain; throw error }
    }

    /// Refresh the existing location/channel without creating a new connection.
    public func refresh() async throws {
        guard case .simulating(let coordinate) = state else { throw LocsimError.restoreRequired }
        try await set(coordinate)
    }

    public func restore() async throws {
        guard !busy else { throw LocsimError.busy }
        guard state != .disconnected else { throw LocsimError.notConnected }
        busy = true
        defer { busy = false }
        do {
            try await transport.clear()
            state = .restoring
        } catch { state = .uncertain; throw error }
    }

    public func finishRestore(verified: Bool) {
        guard !busy, state == .restoring else { return }
        state = verified ? .ready : .uncertain
    }

    public func markInterrupted() {
        interruptionGeneration += 1
        if isSimulating || state == .restoring { state = .uncertain }
    }

    private var isSimulating: Bool {
        if case .simulating = state { return true }
        return false
    }
}
