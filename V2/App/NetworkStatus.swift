import Foundation
import Network
import Combine
import LocsimCore

/// Interface-specific observers avoid treating a local VPN as internet access.
@MainActor
final class NetworkStatus: ObservableObject {
    @Published private(set) var snapshot = NetworkSnapshot(wifi: false, cellular: false, observed: false)
    var onChange: ((NetworkSnapshot) -> Void)?
    private let wifi = NWPathMonitor(requiredInterfaceType: .wifi)
    private let cellular = NWPathMonitor(requiredInterfaceType: .cellular)
    private let queue = DispatchQueue(label: "app.locsim.network")
    private var sawWiFi = false, sawCellular = false
    init() {
        wifi.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor in self?.update(wifi: available, cellular: nil) }
        }
        cellular.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor in self?.update(wifi: nil, cellular: available) }
        }
        wifi.start(queue: queue); cellular.start(queue: queue)
    }
    private func update(wifi: Bool?, cellular: Bool?) {
        var next = snapshot
        if let wifi { next.wifi = wifi; sawWiFi = true }
        if let cellular { next.cellular = cellular; sawCellular = true }
        next.observed = sawWiFi && sawCellular
        snapshot = next; onChange?(next)
    }
    var label: String {
        guard snapshot.observed else { return "Checking connections…" }
        if snapshot.wifi { return "Wi-Fi is available" }
        return snapshot.cellular ? "Mobile data available · no Wi-Fi connection" : "No Wi-Fi or mobile-data connection detected"
    }
    deinit { wifi.cancel(); cellular.cancel() }
}
