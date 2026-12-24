import Foundation
import CoreLocation
import Combine

struct TrackSample: Hashable {
    let coordinate: CLLocationCoordinate2D
    let altitudeMeters: Double
    let timestamp: Date

    static func == (lhs: TrackSample, rhs: TrackSample) -> Bool {
        lhs.timestamp == rhs.timestamp && lhs.altitudeMeters == rhs.altitudeMeters && lhs.coordinate.latitude == rhs.coordinate.latitude && lhs.coordinate.longitude == rhs.coordinate.longitude
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(timestamp)
        hasher.combine(altitudeMeters)
        hasher.combine(coordinate.latitude)
        hasher.combine(coordinate.longitude)
    }
}

@MainActor
final class LocationService: NSObject, ObservableObject {
    @Published private(set) var currentCoordinate: CLLocationCoordinate2D?
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var isRecording = false
    @Published private(set) var samples: [TrackSample] = []

    private let manager = CLLocationManager()

    override init() {
        authorizationStatus = manager.authorizationStatus
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = 5
    }

    var recordedCoordinates: [CLLocationCoordinate2D] {
        samples.map(\.coordinate)
    }

    var recordedDistanceMeters: Double {
        guard samples.count > 1 else { return 0 }
        var distance = 0.0
        for index in 1..<samples.count {
            distance += GeoMath.distanceMeters(from: samples[index - 1].coordinate, to: samples[index].coordinate)
        }
        return distance
    }

    var recordedAscentMeters: Double {
        guard samples.count > 1 else { return 0 }
        var ascent = 0.0
        for index in 1..<samples.count {
            ascent += max(0, samples[index].altitudeMeters - samples[index - 1].altitudeMeters)
        }
        return ascent
    }

    func requestLocation() {
        switch manager.authorizationStatus {
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            manager.startUpdatingLocation()
        default:
            break
        }
    }

    func startRecording() {
        samples.removeAll()
        isRecording = true
        requestLocation()
    }

    func stopRecording() {
        isRecording = false
        manager.stopUpdatingLocation()
    }

    func clearRecording() {
        samples.removeAll()
    }
}

extension LocationService: CLLocationManagerDelegate {
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus
        if manager.authorizationStatus == .authorizedWhenInUse || manager.authorizationStatus == .authorizedAlways {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        currentCoordinate = location.coordinate

        if isRecording {
            if let previous = samples.last,
               GeoMath.distanceMeters(from: previous.coordinate, to: location.coordinate) < 4 {
                return
            }
            samples.append(TrackSample(coordinate: location.coordinate, altitudeMeters: location.altitude, timestamp: location.timestamp))
        }
    }
}
