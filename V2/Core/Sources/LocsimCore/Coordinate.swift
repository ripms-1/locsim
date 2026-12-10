import Foundation

public struct Coordinate: Codable, Equatable, Sendable {
    public let latitude: Double
    public let longitude: Double
    public init(latitude: Double, longitude: Double) throws {
        guard latitude.isFinite, longitude.isFinite,
              (-90...90).contains(latitude), (-180...180).contains(longitude) else {
            throw LocsimError.invalidCoordinate
        }
        self.latitude = latitude
        self.longitude = longitude
    }
    public var formatted: String { String(format: "%.6f, %.6f", latitude, longitude) }
}

public enum LocsimError: Error, LocalizedError, Equatable {
    case invalidCoordinate, invalidPairing, busy, notConnected, restoreRequired
    public var errorDescription: String? {
        switch self {
        case .invalidCoordinate: return "Enter a latitude from −90 to 90 and longitude from −180 to 180."
        case .invalidPairing: return "Import an RPPairing plist containing matching 32-byte private and public keys and an identifier. A standard USB pairing file is different."
        case .busy: return "Wait for the current device operation to finish."
        case .notConnected: return "Connect to the iPhone developer service first."
        case .restoreRequired: return "Restore real location before starting another simulation."
        }
    }
}

public enum PairingRecord {
    public static func validate(_ data: Data) throws {
        guard data.count <= 1_048_576,
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
              let dictionary = plist as? [String: Any],
              let privateKey = dictionary["private_key"] as? Data, privateKey.count == 32,
              let publicKey = dictionary["public_key"] as? Data, publicKey.count == 32,
              let identifier = dictionary["identifier"] as? String, !identifier.isEmpty else {
            throw LocsimError.invalidPairing
        }
        // Cryptographic key matching and device verification happen in the bridge.
    }
}


/// A cached fix, simulated fix or missing source information is not confirmation.
public enum RestoreVerification {
    public static func accepts(sampleTime: Date, requestedAt: Date, accuracy: Double, simulated: Bool?) -> Bool {
        sampleTime >= requestedAt && accuracy.isFinite && accuracy >= 0 && simulated == false
    }
}
