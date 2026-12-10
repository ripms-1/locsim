import CoreLocation
import Foundation
import LocsimCore

@MainActor
final class LocationVerifier: NSObject, @preconcurrency CLLocationManagerDelegate {
    enum Outcome { case verified, denied, timedOut, unavailable }
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<Outcome, Never>?
    private var requestedAt = Date.distantFuture
    private var timer: DispatchWorkItem?
    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
    }
    func verify() async -> Outcome {
        guard continuation == nil else { return .unavailable }
        return await withCheckedContinuation { continuation in
            self.continuation = continuation
            requestedAt = Date()
            let timer = DispatchWorkItem { [weak self] in self?.finish(.timedOut) }
            self.timer = timer
            DispatchQueue.main.asyncAfter(deadline: .now() + 45, execute: timer)
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .restricted, .denied: finish(.denied)
            case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
            @unknown default: finish(.unavailable)
            }
        }
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard continuation != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: manager.startUpdatingLocation()
        case .restricted, .denied: finish(.denied)
        default: break
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard continuation != nil else { return }
        if locations.contains(where: {
            RestoreVerification.accepts(sampleTime: $0.timestamp, requestedAt: requestedAt,
                accuracy: $0.horizontalAccuracy, simulated: $0.sourceInformation?.isSimulatedBySoftware)
        }) { finish(.verified) }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Core Location may need time to reacquire a fix after simulation stops.
        if (error as? CLError)?.code == .locationUnknown { return }
        finish((error as? CLError)?.code == .denied ? .denied : .unavailable)
    }
    private func finish(_ outcome: Outcome) {
        guard let continuation else { return }
        self.continuation = nil
        timer?.cancel(); timer = nil
        manager.stopUpdatingLocation()
        continuation.resume(returning: outcome)
    }
}
