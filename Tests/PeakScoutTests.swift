import XCTest
import CoreLocation
@testable import PeakScout

final class PeakScoutTests: XCTestCase {
    func testMercatorRoundTrip() {
        let latitude = 37.7456
        let longitude = -119.5936
        let zoom = 12
        let x = GeoMath.globalPixelX(longitude: longitude, zoom: zoom)
        let y = GeoMath.globalPixelY(latitude: latitude, zoom: zoom)
        XCTAssertEqual(GeoMath.longitude(globalPixelX: x, zoom: zoom), longitude, accuracy: 0.000001)
        XCTAssertEqual(GeoMath.latitude(globalPixelY: y, zoom: zoom), latitude, accuracy: 0.000001)
    }

    func testHaversineDistance() {
        let start = CLLocationCoordinate2D(latitude: 37.0, longitude: -122.0)
        let end = CLLocationCoordinate2D(latitude: 37.0, longitude: -121.99)
        let distance = GeoMath.distanceMeters(from: start, to: end)
        XCTAssertEqual(distance, 887, accuracy: 30)
    }

    func testTrailLength() {
        let points = [
            TrailPoint(latitude: 37.0, longitude: -122.0),
            TrailPoint(latitude: 37.0, longitude: -121.99)
        ]
        XCTAssertEqual(Trail.length(of: points), 887, accuracy: 30)
    }
}
