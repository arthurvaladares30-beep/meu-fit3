// Meu Fit3 – app de iPhone para a Galaxy Fit3.
// SPDX-License-Identifier: GPL-3.0-only
import CoreLocation
import Fit3Kit

/// Descobre em que cidade o iPhone está, para o clima. Só com o app aberto.
@MainActor
final class WeatherLocation: NSObject {
    enum Failure: Error { case denied, unavailable }

    private let manager = CLLocationManager()
    private var waiting: [CheckedContinuation<CLLocation, Error>] = []

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
    }

    var isDenied: Bool { [.denied, .restricted].contains(manager.authorizationStatus) }

    func find() async throws -> WeatherCity {
        let here = try await position()
        let place = try? await CLGeocoder().reverseGeocodeLocation(here, preferredLocale: Locale(identifier: "pt_BR")).first
        return .nearby(latitude: here.coordinate.latitude, longitude: here.coordinate.longitude,
                       name: place?.locality ?? place?.subAdministrativeArea, admin1: place?.administrativeArea,
                       country: place?.country, timezone: place?.timeZone?.identifier ?? TimeZone.current.identifier)
    }

    private func position() async throws -> CLLocation {
        if isDenied { throw Failure.denied }
        return try await withCheckedThrowingContinuation { continuation in
            waiting.append(continuation)
            guard waiting.count == 1 else { return }
            if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.requestLocation() }
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        let all = waiting
        waiting = []
        all.forEach { $0.resume(with: result) }
    }
}

// O iOS chama estes métodos na fila onde o gerente foi criado, a principal.
extension WeatherLocation: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        MainActor.assumeIsolated {
            guard !waiting.isEmpty else { return }
            switch self.manager.authorizationStatus {
            case .notDetermined: break
            case .denied, .restricted: finish(.failure(Failure.denied))
            default: self.manager.requestLocation()
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated { if let last = locations.last { finish(.success(last)) } }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { finish(.failure(isDenied ? Failure.denied : Failure.unavailable)) }
    }
}
