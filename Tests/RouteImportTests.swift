import XCTest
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
