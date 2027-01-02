import CoreLocation
import MapKit

/// Finds grocery stores or restaurants near the phone, or near a typed postal
/// code or town.
///
/// Location is asked for only when "near me" is tapped, used once for an
/// Apple Maps search, and not stored. What *is* kept is the store you pick —
/// its name, address, and coordinates — so you can see it in Settings.
@MainActor
final class StoreFinder: NSObject, CLLocationManagerDelegate {
    enum FinderError: LocalizedError {
        case locationDenied, notFound
        var errorDescription: String? {
            switch self {
            case .locationDenied: return "Location isn't available. Type a ZIP code or town instead."
            case .notFound: return "Couldn't find that place. Check it and try again."
            }
        }
    }

    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation, Error>?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func nearMe() async throws -> [StoreInfo] {
        try await search(around: try await currentLocation())
    }

    func near(place: String) async throws -> [StoreInfo] {
        let placemarks = try? await CLGeocoder().geocodeAddressString(place)
        guard let location = placemarks?.first?.location else { throw FinderError.notFound }
        return try await search(around: location)
    }

    /// Restaurants, by name or kind of food, or just whatever's near.
    func restaurantsNearMe(_ name: String = "") async throws -> [Restaurant] {
        try await restaurants(name, around: try await currentLocation())
    }

    func restaurants(_ name: String = "", near place: String) async throws -> [Restaurant] {
        let placemarks = try? await CLGeocoder().geocodeAddressString(place)
        guard let location = placemarks?.first?.location else { throw FinderError.notFound }
        return try await restaurants(name, around: location)
    }

    private func restaurants(_ name: String, around location: CLLocation) async throws -> [Restaurant] {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let found = await items(around: location, for: [name.isEmpty ? "restaurants" : name], of: [.restaurant, .cafe, .bakery, .brewery])
        var list = DiscoverPreferences()
        for item in found {
            let mark = item.placemark
            let area = [mark.locality, mark.administrativeArea].compactMap { $0 }.joined(separator: ", ")
            if let place = Restaurant.named(item.name ?? "", address: mark.title ?? "", area: area) { list.add(place) }
        }
        return list.restaurants
    }

    private func search(around location: CLLocation) async throws -> [StoreInfo] {
        var seen = Set<String>()
        return await items(around: location, for: ["grocery store", "supermarket"], of: [.foodMarket])
            .compactMap { item -> StoreInfo? in
                let name = item.name ?? "Store"
                let address = item.placemark.title ?? ""
                guard seen.insert("\(name)|\(address)").inserted else { return nil }
                return StoreInfo(name: name, address: address,
                                 latitude: item.placemark.coordinate.latitude,
                                 longitude: item.placemark.coordinate.longitude)
            }
    }

    /// Nearest first.
    private func items(around location: CLLocation, for texts: [String], of kinds: [MKPointOfInterestCategory]) async -> [MKMapItem] {
        let region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 16_000, longitudinalMeters: 16_000)
        var found: [MKMapItem] = []
        for text in texts {
            let request = MKLocalSearch.Request()
            request.naturalLanguageQuery = text
            request.region = region
            request.resultTypes = .pointOfInterest
            request.pointOfInterestFilter = MKPointOfInterestFilter(including: kinds)
            if let response = try? await MKLocalSearch(request: request).start() { found += response.mapItems }
        }
        return found.sorted { distance($0, location) < distance($1, location) }
    }

    private func distance(_ item: MKMapItem, _ location: CLLocation) -> CLLocationDistance {
        let c = item.placemark.coordinate
        return CLLocation(latitude: c.latitude, longitude: c.longitude).distance(from: location)
    }

    private func currentLocation() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            switch manager.authorizationStatus {
            case .notDetermined: manager.requestWhenInUseAuthorization()
            case .authorizedAlways, .authorizedWhenInUse: manager.requestLocation()
            default: finish(.failure(FinderError.locationDenied))
            }
        }
    }

    private func finish(_ result: Result<CLLocation, Error>) {
        continuation?.resume(with: result)
        continuation = nil
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            guard self.continuation != nil else { return }
            switch status {
            case .authorizedAlways, .authorizedWhenInUse: self.manager.requestLocation()
            case .notDetermined: break
            default: self.finish(.failure(FinderError.locationDenied))
            }
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor in self.finish(.success(location)) }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(.failure(FinderError.locationDenied)) }
    }
}
