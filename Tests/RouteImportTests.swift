import XCTest
import CoreLocation
@testable import PeakScout

final class RouteImportTests: XCTestCase {
    func testGPXImportParsesTrackElevationAndName() throws {
        let gpx = """
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="PeakScoutTest">
          <trk>
            <name>Test Ridge</name>
            <trkseg>
              <trkpt lat="37.0" lon="-122.0"><ele>100</ele></trkpt>
              <trkpt lat="37.005" lon="-122.0"><ele>150</ele></trkpt>
              <trkpt lat="37.010" lon="-122.0"><ele>125</ele></trkpt>
            </trkseg>
          </trk>
        </gpx>
        """.data(using: .utf8)!

        let route = try RouteFileParser.parse(data: gpx, filename: "ridge.gpx")
        XCTAssertEqual(route.name, "Test Ridge")
        XCTAssertEqual(route.points.count, 3)
        XCTAssertEqual(route.points[1].elevationMeters, 150)
    }

    func testImportedRouteCodableRoundTrip() throws {
        let route = ImportedRoute(
            name: "Saved ridge",
            sourceFilename: "ridge.gpx",
            segments: [[
                RoutePoint(coordinate: CLLocationCoordinate2D(latitude: 37, longitude: -122), elevationMeters: 100, timestamp: Date(timeIntervalSince1970: 100)),
                RoutePoint(coordinate: CLLocationCoordinate2D(latitude: 37.01, longitude: -122), elevationMeters: 120, timestamp: nil)
            ]]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(ImportedRoute.self, from: encoder.encode(route))

        XCTAssertEqual(decoded.id, route.id)
        XCTAssertEqual(decoded.name, route.name)
        XCTAssertEqual(decoded.points.count, 2)
        XCTAssertEqual(decoded.points[0].elevationMeters, 100)
        XCTAssertEqual(decoded.distanceMeters, route.distanceMeters, accuracy: 0.001)
    }

    func testGPXExporterRoundTripsThroughParser() throws {
        let route = ImportedRoute(
            name: "Ridge & Views",
            sourceFilename: "memory",
            segments: [[
                RoutePoint(coordinate: CLLocationCoordinate2D(latitude: 37, longitude: -122), elevationMeters: 100, timestamp: nil),
                RoutePoint(coordinate: CLLocationCoordinate2D(latitude: 37.01, longitude: -122), elevationMeters: 120, timestamp: nil)
            ]]
        )

        let xml = GPXExporter.xml(for: route)
        let parsed = try RouteFileParser.parse(data: Data(xml.utf8), filename: "export.gpx")

        XCTAssertTrue(xml.contains("Ridge &amp; Views"))
        XCTAssertEqual(parsed.name, route.name)
        XCTAssertEqual(parsed.points.count, 2)
        XCTAssertEqual(parsed.points[1].elevationMeters, 120)
    }

    func testTrailGraphRoutesAcrossConnectedWays() throws {
        func makeTrail(id: String, coordinates: [(Double, Double)]) -> Trail {
            let points = coordinates.map { TrailPoint(latitude: $0.0, longitude: $0.1) }
            return Trail(id: id, name: id, highway: "path", sacScale: nil, surface: nil, visibility: nil, points: points, lengthMeters: Trail.length(of: points))
        }

        let trails = [
            makeTrail(id: "a", coordinates: [(37.0, -122.0), (37.0, -121.99)]),
            makeTrail(id: "b", coordinates: [(37.0, -121.99), (37.01, -121.99)])
        ]
        let graph = TrailGraph(trails: trails)
        let route = graph.route(
            from: CLLocationCoordinate2D(latitude: 37.0, longitude: -122.0),
            to: CLLocationCoordinate2D(latitude: 37.01, longitude: -121.99)
        )

        XCTAssertNotNil(route)
        XCTAssertGreaterThanOrEqual(route?.count ?? 0, 3)
        XCTAssertEqual(route?.last?.latitude ?? 0, 37.01, accuracy: 0.000001)
    }

    func testAnalyzerCountsInitialDescents() throws {
        let gpx = """
        <gpx><trk><name>Descent</name><trkseg>
        <trkpt lat="37.000" lon="-122.0"><ele>220</ele></trkpt>
        <trkpt lat="37.005" lon="-122.0"><ele>190</ele></trkpt>
        <trkpt lat="37.010" lon="-122.0"><ele>155</ele></trkpt>
        <trkpt lat="37.015" lon="-122.0"><ele>120</ele></trkpt>
        </trkseg></trk></gpx>
        """.data(using: .utf8)!
        let route = try RouteFileParser.parse(data: gpx, filename: "descent.gpx")
        let profile = RouteAnalyzer.analyze(route: route, patch: nil, mode: .total)

        XCTAssertNotNil(profile)
        XCTAssertGreaterThan(profile?.descentMeters ?? 0, 80)
        XCTAssertLessThan(profile?.ascentMeters ?? 1, 5)
    }

    func testAnalyzerProducesProfileAndMeaningfulTotals() throws {
        let gpx = """
        <gpx><trk><name>Test</name><trkseg>
        <trkpt lat="37.000" lon="-122.0"><ele>100</ele></trkpt>
        <trkpt lat="37.005" lon="-122.0"><ele>150</ele></trkpt>
        <trkpt lat="37.010" lon="-122.0"><ele>145</ele></trkpt>
        <trkpt lat="37.015" lon="-122.0"><ele>220</ele></trkpt>
        <trkpt lat="37.020" lon="-122.0"><ele>130</ele></trkpt>
        </trkseg></trk></gpx>
        """.data(using: .utf8)!
        let route = try RouteFileParser.parse(data: gpx, filename: "test.gpx")
        let profile = RouteAnalyzer.analyze(route: route, patch: nil, mode: .meaningful)

        XCTAssertNotNil(profile)
        XCTAssertGreaterThan(profile?.totalDistanceMeters ?? 0, 1_000)
        XCTAssertGreaterThan(profile?.ascentMeters ?? 0, 50)
        XCTAssertGreaterThan(profile?.descentMeters ?? 0, 20)
        XCTAssertNotNil(profile?.point(atDistance: (profile?.totalDistanceMeters ?? 0) / 2))
    }
}
