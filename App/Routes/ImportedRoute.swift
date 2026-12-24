import Foundation
import CoreLocation

struct RoutePoint: Hashable {
    let coordinate: CLLocationCoordinate2D
    let elevationMeters: Double?
    let timestamp: Date?

    static func == (lhs: RoutePoint, rhs: RoutePoint) -> Bool {
        lhs.coordinate.latitude == rhs.coordinate.latitude &&
        lhs.coordinate.longitude == rhs.coordinate.longitude &&
        lhs.elevationMeters == rhs.elevationMeters &&
        lhs.timestamp == rhs.timestamp
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(coordinate.latitude)
        hasher.combine(coordinate.longitude)
        hasher.combine(elevationMeters)
        hasher.combine(timestamp)
    }
}

struct RouteWaypoint: Identifiable, Hashable {
    let id = UUID()
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: RouteWaypoint, rhs: RouteWaypoint) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct ImportedRoute: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let sourceFilename: String
    let segments: [[RoutePoint]]

    var points: [RoutePoint] {
        segments.flatMap { $0 }
    }

    var coordinates: [CLLocationCoordinate2D] {
        points.map(\.coordinate)
    }

    var boundingBox: (southwest: CLLocationCoordinate2D, northeast: CLLocationCoordinate2D)? {
        let allPoints = points
        guard !allPoints.isEmpty else { return nil }
        let latitudes = allPoints.map { $0.coordinate.latitude }
        let longitudes = allPoints.map { $0.coordinate.longitude }
        return (
            CLLocationCoordinate2D(latitude: latitudes.min() ?? 0, longitude: longitudes.min() ?? 0),
            CLLocationCoordinate2D(latitude: latitudes.max() ?? 0, longitude: longitudes.max() ?? 0)
        )
    }

    var center: CLLocationCoordinate2D {
        guard let box = boundingBox else { return kCLLocationCoordinate2DInvalid }
        return CLLocationCoordinate2D(
            latitude: (box.southwest.latitude + box.northeast.latitude) / 2,
            longitude: (box.southwest.longitude + box.northeast.longitude) / 2
        )
    }

    var horizontalSpanMeters: Double {
        guard let box = boundingBox else { return 0 }
        let centerLatitude = (box.southwest.latitude + box.northeast.latitude) / 2
        let westEast = GeoMath.distanceMeters(
            from: CLLocationCoordinate2D(latitude: centerLatitude, longitude: box.southwest.longitude),
            to: CLLocationCoordinate2D(latitude: centerLatitude, longitude: box.northeast.longitude)
        )
        let southNorth = GeoMath.distanceMeters(
            from: CLLocationCoordinate2D(latitude: box.southwest.latitude, longitude: center.longitude),
            to: CLLocationCoordinate2D(latitude: box.northeast.latitude, longitude: center.longitude)
        )
        return max(westEast, southNorth)
    }

    static func == (lhs: ImportedRoute, rhs: ImportedRoute) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
