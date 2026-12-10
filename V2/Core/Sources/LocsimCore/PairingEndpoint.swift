import Foundation

public struct PairingEndpoint: Equatable, Sendable {
    public let port: UInt16
    public let source: String
    public var address: String { "10.7.0.1:\(port)" }
    public static func choose(override: String, discovered: [Int], lastSuccessful: UInt16? = nil) throws -> Self {
        let text = override.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty {
            guard let port = UInt16(text), port > 0 else { throw SelectionError.invalidPort }
            return Self(port: port, source: "Manual")
        }
        let ports = Set(discovered.filter { (1...65535).contains($0) })
        guard ports.count <= 1 else { throw SelectionError.ambiguous }
        if let port = ports.first { return Self(port: UInt16(port), source: "Bonjour") }
        if let lastSuccessful, lastSuccessful > 0 { return Self(port: lastSuccessful, source: "Last successful connection") }
        return Self(port: 49152, source: "Fallback; discovery unavailable")
    }
    public enum SelectionError: Error, LocalizedError {
        case invalidPort, ambiguous
        public var errorDescription: String? {
            switch self {
            case .invalidPort: return "Remote pairing port must be a number from 1 to 65535, or leave it empty for automatic discovery."
            case .ambiguous: return "More than one local pairing port was discovered. Enter the verified remote pairing port manually."
            }
        }
    }
}
