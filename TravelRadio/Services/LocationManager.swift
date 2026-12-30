import Foundation
import CoreLocation
import Observation

@MainActor
@Observable
final class LocationManager: NSObject, CLLocationManagerDelegate {
    static let shared = LocationManager()

    private let manager = CLLocationManager()
    private(set) var location: CLLocation?
    private(set) var authorization: CLAuthorizationStatus = .notDetermined
    private(set) var heading: Double?
    private(set) var speedMps: Double = 0
    /// Direction of travel (degrees) while moving; nil when parked or unknown.
    private(set) var course: Double?
    var onSignificantMove: ((CLLocation) -> Void)?

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        manager.distanceFilter = 300
        authorization = manager.authorizationStatus
    }

    var denied: Bool { authorization == .denied || authorization == .restricted }

    func start() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        #if os(tvOS)
        // Apple TV has no GPS: one approximate fix from Wi-Fi is all it can do.
        manager.requestLocation()
        #else
        manager.startUpdatingLocation()
        #if !os(visionOS) && !os(watchOS)
        if CLLocationManager.headingAvailable() { manager.startUpdatingHeading() }
        #endif
        #endif
    }

    /// One fix and done (Apple Watch, Apple TV): saves battery.
    func startOneShot() {
        if authorization == .notDetermined { manager.requestWhenInUseAuthorization() }
        manager.requestLocation()
    }

    func requestOnce() { manager.requestLocation() }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let status = m.authorizationStatus
        Task { @MainActor in
            self.authorization = status
            #if os(tvOS) || os(watchOS)
            if status == .authorizedWhenInUse || status == .authorizedAlways { self.manager.requestLocation() }
            #elseif os(visionOS)
            if status == .authorizedWhenInUse { self.manager.startUpdatingLocation() }
            #else
            if status == .authorizedWhenInUse || status == .authorizedAlways { self.manager.startUpdatingLocation() }
            #endif
        }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            self.location = loc
            self.speedMps = max(0, loc.speed)
            if loc.course >= 0, loc.speed > 2 { self.course = loc.course }
            else if loc.speed >= 0, loc.speed < 1 { self.course = nil }
            self.onSignificantMove?(loc)
        }
    }

    #if !os(tvOS) && !os(visionOS)
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let h = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        Task { @MainActor in self.heading = h }
    }
    #endif

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {}
}
