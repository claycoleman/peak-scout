import Foundation
import CoreLocation
import simd

enum GeoMath {
    static let tileSize: Double = 256
    static let earthRadiusMeters: Double = 6_378_137

    static func scale(atZoom zoom: Int) -> Double {
        pow(2.0, Double(zoom))
    }

    static func globalPixelX(longitude: Double, zoom: Int) -> Double {
        (longitude + 180.0) / 360.0 * scale(atZoom: zoom) * tileSize
    }

    static func globalPixelY(latitude: Double, zoom: Int) -> Double {
        let clippedLatitude = max(min(latitude, 85.05112878), -85.05112878)
        let sine = sin(clippedLatitude * .pi / 180.0)
        return (0.5 - log((1 + sine) / (1 - sine)) / (4 * .pi)) * scale(atZoom: zoom) * tileSize
    }

    static func longitude(globalPixelX x: Double, zoom: Int) -> Double {
        x / (scale(atZoom: zoom) * tileSize) * 360.0 - 180.0
    }

    static func latitude(globalPixelY y: Double, zoom: Int) -> Double {
        let n = .pi - 2.0 * .pi * y / (scale(atZoom: zoom) * tileSize)
        return 180.0 / .pi * atan(0.5 * (exp(n) - exp(-n)))
    }

    static func tileX(longitude: Double, zoom: Int) -> Int {
        Int(floor(globalPixelX(longitude: longitude, zoom: zoom) / tileSize))
    }

    static func tileY(latitude: Double, zoom: Int) -> Int {
        Int(floor(globalPixelY(latitude: latitude, zoom: zoom) / tileSize))
    }

    static func tileLongitude(x: Int, zoom: Int) -> Double {
        longitude(globalPixelX: Double(x) * tileSize, zoom: zoom)
    }

    static func tileLatitude(y: Int, zoom: Int) -> Double {
        latitude(globalPixelY: Double(y) * tileSize, zoom: zoom)
    }

    static func metersPerPixel(latitude: Double, zoom: Int) -> Double {
        cos(latitude * .pi / 180.0) * 2.0 * .pi * earthRadiusMeters / (scale(atZoom: zoom) * tileSize)
    }

    static func distanceMeters(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) -> Double {
        let phi1 = start.latitude * .pi / 180
        let phi2 = end.latitude * .pi / 180
        let deltaPhi = (end.latitude - start.latitude) * .pi / 180
        let deltaLambda = (end.longitude - start.longitude) * .pi / 180
        let a = sin(deltaPhi / 2) * sin(deltaPhi / 2) + cos(phi1) * cos(phi2) * sin(deltaLambda / 2) * sin(deltaLambda / 2)
        return 2 * earthRadiusMeters * atan2(sqrt(a), sqrt(1 - a))
    }

    static func distanceMeters(from point: CLLocationCoordinate2D, toSegmentStart start: CLLocationCoordinate2D, end: CLLocationCoordinate2D) -> Double {
        let metersPerDegreeLatitude = 111_132.954
        let metersPerDegreeLongitude = metersPerDegreeLatitude * cos(point.latitude * .pi / 180)

        func planar(_ coordinate: CLLocationCoordinate2D) -> SIMD2<Double> {
            SIMD2(
                (coordinate.longitude - point.longitude) * metersPerDegreeLongitude,
                (coordinate.latitude - point.latitude) * metersPerDegreeLatitude
            )
        }

        let a = planar(start)
        let b = planar(end)
        let segment = b - a
        let lengthSquared = simd_length_squared(segment)
        guard lengthSquared > 0.0001 else {
            return simd_length(a)
        }
        let amount = max(0, min(1, -simd_dot(a, segment) / lengthSquared))
        let closest = a + segment * amount
        return simd_length(closest)
    }
}

extension CLLocationCoordinate2D {
    var isValidCoordinate: Bool {
        CLLocationCoordinate2DIsValid(self)
    }
}
