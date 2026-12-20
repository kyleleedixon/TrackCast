import CoreLocation
import Foundation

/// One-shot "where am I". For the Nearby sort, coordinates are rounded to about
/// 1 km before leaving the phone. For an on-site report (`precise`), the exact
/// point goes to the server once, which keeps only the distance to the track.
@MainActor
final class LocationService: NSObject, CLLocationManagerDelegate {
    enum LocationError: LocalizedError {
        case denied
        case unavailable

        var errorDescription: String? {
            switch self {
            case .denied: return "Location is off for TrackCast. Turn it on in Settings to sort by distance."
            case .unavailable: return "Couldn't get your location. Try again in a moment."
            }
        }
    }

    private let manager = CLLocationManager()
    private let precise: Bool
    private var continuation: CheckedContinuation<CLLocationCoordinate2D, Error>?

    init(precise: Bool = false) {
        self.precise = precise
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = precise ? kCLLocationAccuracyHundredMeters : kCLLocationAccuracyKilometer
    }

    func currentLocation() async throws -> CLLocationCoordinate2D {
        switch manager.authorizationStatus {
        case .denied, .restricted:
            throw LocationError.denied
        default:
            break
        }
        if let pending = continuation {
            continuation = nil
            pending.resume(throwing: LocationError.unavailable)
        }
        return try await withCheckedThrowingContinuation { cont in
            continuation = cont
            if manager.authorizationStatus == .notDetermined {
                manager.requestWhenInUseAuthorization()
            } else {
                manager.requestLocation()
            }
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard self.continuation != nil else { return }
            switch status {
            case .authorizedWhenInUse, .authorizedAlways:
                self.manager.requestLocation()
            case .denied, .restricted:
                self.finish(.failure(LocationError.denied))
            default:
                break
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let last = locations.last else { return }
        let exact = last.coordinate
        Task { @MainActor in
            let point = self.precise ? exact : CLLocationCoordinate2D(
                latitude: (exact.latitude * 100).rounded() / 100,
                longitude: (exact.longitude * 100).rounded() / 100
            )
            self.finish(.success(point))
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(.failure(LocationError.unavailable)) }
    }

    private func finish(_ result: Result<CLLocationCoordinate2D, Error>) {
        guard let cont = continuation else { return }
        continuation = nil
        cont.resume(with: result)
    }
}
