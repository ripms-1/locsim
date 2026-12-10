import Foundation
import LocsimCore

/// The C/Rust bridge is blocking and owns a live developer-service session.
/// A dedicated queue keeps every native call off the UI thread and in order.
final class DeviceBridge: DeviceTransport, @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.locsim.device", qos: .userInitiated)
    private var handle: OpaquePointer?

    private func perform<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result { try body() }) }
        }
    }
    private func check(_ code: Int32, _ error: UnsafeMutablePointer<CChar>?) throws {
        defer { if let error { locsim_string_free(error) } }
        guard code == 0 else {
            throw NSError(domain: "LocsimDevice", code: Int(code), userInfo: [NSLocalizedDescriptionKey: error.map { String(cString: $0) } ?? "Device operation failed. Reconnect and restore."])
        }
    }
    func connect(pairing: Data, endpoint: String) async throws {
        try await perform { [self] in
            if let handle { locsim_disconnect(handle); self.handle = nil }
            var error: UnsafeMutablePointer<CChar>?
            handle = pairing.withUnsafeBytes { bytes in
                endpoint.withCString { address in
                    locsim_connect(bytes.bindMemory(to: UInt8.self).baseAddress, pairing.count, address, &error)
                }
            }
            try check(handle == nil ? -1 : 0, error)
        }
    }
    func set(_ coordinate: Coordinate) async throws {
        try await perform { [self] in
            var error: UnsafeMutablePointer<CChar>?
            let code = locsim_set(handle, coordinate.latitude, coordinate.longitude, &error)
            try check(code, error)
        }
    }
    func clear() async throws {
        try await perform { [self] in
            var error: UnsafeMutablePointer<CChar>?
            let code = locsim_clear(handle, &error)
            try check(code, error)
        }
    }
    func disconnect() async {
        _ = try? await perform { [self] in
            if let handle { locsim_disconnect(handle); self.handle = nil }
        }
    }
}
