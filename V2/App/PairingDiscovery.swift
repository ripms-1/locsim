import Foundation
import Darwin

/// Resolves advertised ports, never scans ports or connects to other devices.
/// Only service addresses belonging to this iPhone's own interfaces are accepted.
@MainActor
// Both delegates are delivered on the main run loop where browsing starts.
final class PairingDiscovery: NSObject, @preconcurrency NetServiceBrowserDelegate, @preconcurrency NetServiceDelegate {
    private var browser: NetServiceBrowser?
    private var services: [NetService] = []
    private var ports = Set<Int>()
    private var continuation: CheckedContinuation<[Int], Never>?
    private var timeout: DispatchWorkItem?

    func discover() async -> [Int] {
        guard continuation == nil else { return [] }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            ports = []; services = []
            let browser = NetServiceBrowser(); self.browser = browser
            browser.delegate = self
            browser.searchForServices(ofType: "_remotepairing._tcp.", inDomain: "local.")
            let timeout = DispatchWorkItem { [weak self] in self?.finish() }
            self.timeout = timeout
            DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: timeout)
        }
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard continuation != nil else { return }
        services.append(service); service.delegate = self; service.resolve(withTimeout: 4)
    }
    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) { finish() }
    func netServiceDidResolveAddress(_ sender: NetService) {
        guard continuation != nil, sender.port > 0, sender.port <= 65535 else { return }
        let own = Self.interfaceAddresses()
        let advertised = Set((sender.addresses ?? []).compactMap { data -> String? in
            data.withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress, data.count >= MemoryLayout<sockaddr>.size else { return nil }
                let address = base.assumingMemoryBound(to: sockaddr.self)
                guard Int(address.pointee.sa_len) <= data.count else { return nil }
                return Self.numericAddress(address)
            }
        })
        if !own.isDisjoint(with: advertised) { ports.insert(sender.port) }
    }
    private func finish() {
        guard let continuation else { return }
        self.continuation = nil
        timeout?.cancel(); timeout = nil
        browser?.stop(); browser?.delegate = nil; browser = nil
        for service in services { service.stop(); service.delegate = nil }
        services = []
        continuation.resume(returning: ports.sorted())
    }
    private static func numericAddress(_ address: UnsafePointer<sockaddr>) -> String? {
        guard address.pointee.sa_family == AF_INET || address.pointee.sa_family == AF_INET6 else { return nil }
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &buffer, socklen_t(buffer.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: buffer).split(separator: "%").first.map(String.init)
    }
    private static func interfaceAddresses() -> Set<String> {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var result = Set<String>(), cursor = first
        while let item = cursor {
            if let address = item.pointee.ifa_addr, let value = numericAddress(UnsafePointer(address)) { result.insert(value) }
            cursor = item.pointee.ifa_next
        }
        return result
    }
}
