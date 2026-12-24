import Foundation
import CoreLocation

struct RoutePoint: Hashable, Codable {
    let coordinate: CLLocationCoordinate2D
    let elevationMeters: Double?
    let timestamp: Date?

    enum CodingKeys: String, CodingKey {
        case latitude
        case longitude
        case elevationMeters
        case timestamp
    }

    init(coordinate: CLLocationCoordinate2D, elevationMeters: Double?, timestamp: Date?) {
        self.coordinate = coordinate
        self.elevationMeters = elevationMeters
        self.timestamp = timestamp
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        coordinate = CLLocationCoordinate2D(
            latitude: try container.decode(Double.self, forKey: .latitude),
            longitude: try container.decode(Double.self, forKey: .longitude)
        )
        elevationMeters = try container.decodeIfPresent(Double.self, forKey: .elevationMeters)
        timestamp = try container.decodeIfPresent(Date.self, forKey: .timestamp)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(coordinate.latitude, forKey: .latitude)
        try container.encode(coordinate.longitude, forKey: .longitude)
        try container.encodeIfPresent(elevationMeters, forKey: .elevationMeters)
        try container.encodeIfPresent(timestamp, forKey: .timestamp)
    }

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

struct ImportedRoute: Identifiable, Hashable, Codable {
    let id: UUID
    let name: String
    let sourceFilename: String
    let segments: [[RoutePoint]]

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case sourceFilename
        case segments
    }

    init(id: UUID = UUID(), name: String, sourceFilename: String, segments: [[RoutePoint]]) {
        self.id = id
        self.name = name
        self.sourceFilename = sourceFilename
        self.segments = segments
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try container.decode(String.self, forKey: .name)
        sourceFilename = try container.decode(String.self, forKey: .sourceFilename)
        segments = try container.decode([[RoutePoint]].self, forKey: .segments)
    }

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

    var distanceMeters: Double {
        segments.reduce(0) { total, segment in
            guard segment.count > 1 else { return total }
            var segmentDistance = 0.0
            for index in 1..<segment.count {
                segmentDistance += GeoMath.distanceMeters(from: segment[index - 1].coordinate, to: segment[index].coordinate)
            }
            return total + segmentDistance
        }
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
