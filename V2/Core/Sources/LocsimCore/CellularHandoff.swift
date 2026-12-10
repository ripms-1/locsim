import Foundation

public struct NetworkSnapshot: Equatable, Sendable {
    public var wifi: Bool
    public var cellular: Bool
    public var observed: Bool
    public init(wifi: Bool, cellular: Bool, observed: Bool = true) {
        self.wifi = wifi; self.cellular = cellular; self.observed = observed
    }
    public var cellularOnly: Bool { observed && cellular && !wifi }
    public var offline: Bool { observed && !cellular && !wifi }
}

public struct CellularHandoff: Equatable, Sendable {
    public enum Stage: Equatable, Sendable {
        case idle, waitingForOffline, connectingOffline, waitingForCellular, verifying, active, failed(String)
    }
    public private(set) var stage: Stage = .idle
    public init() {}
    public var locksControls: Bool {
        switch stage {
        case .waitingForOffline, .connectingOffline, .waitingForCellular, .verifying: return true
        default: return false
        }
    }
    public mutating func begin(_ network: NetworkSnapshot) throws {
        guard stage == .idle || isFailed else { throw HandoffError.wrongStep }
        guard network.cellularOnly else { throw HandoffError.needCellular }
        stage = .waitingForOffline
    }
    public mutating func startOffline(_ network: NetworkSnapshot) throws {
        guard stage == .waitingForOffline else { throw HandoffError.wrongStep }
        guard network.offline else { throw HandoffError.needOffline }
        stage = .connectingOffline
    }
    public mutating func connectedOffline() throws {
        guard stage == .connectingOffline else { throw HandoffError.wrongStep }
        stage = .waitingForCellular
    }
    public mutating func startVerification(_ network: NetworkSnapshot) throws {
        guard stage == .waitingForCellular || stage == .active else { throw HandoffError.wrongStep }
        guard network.cellularOnly else { throw HandoffError.needCellular }
        stage = .verifying
    }
    public mutating func verified(_ network: NetworkSnapshot) throws {
        guard stage == .verifying else { throw HandoffError.wrongStep }
        guard network.cellularOnly else {
            stage = .waitingForCellular
            throw HandoffError.needCellular
        }
        stage = .active
    }
    public mutating func networkChanged(_ network: NetworkSnapshot) {
        if stage == .active && !network.cellularOnly { stage = .waitingForCellular }
    }
    public mutating func fail(_ message: String) { stage = .failed(message) }
    public mutating func reset() { stage = .idle }
    private var isFailed: Bool { if case .failed = stage { return true }; return false }
    public enum HandoffError: Error, LocalizedError {
        case wrongStep, needCellular, needOffline
        public var errorDescription: String? {
            switch self {
            case .wrongStep: return "Complete the current cellular setup step first."
            case .needCellular: return "Keep Wi-Fi off and wait for mobile data to reconnect before continuing."
            case .needOffline: return "Turn Airplane Mode on, keep Wi-Fi off, and wait until mobile data is disconnected."
            }
        }
    }
}
