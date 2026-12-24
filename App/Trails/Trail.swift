import Foundation
import CoreLocation
import simd

struct TrailPoint: Hashable {
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct Trail: Identifiable, Hashable {
    let id: String
    let name: String
    let highway: String
    let sacScale: String?
    let surface: String?
    let visibility: String?
    let points: [TrailPoint]
    let lengthMeters: Double

    var lengthKilometers: Double {
        lengthMeters / 1000
    }

    var difficultyLabel: String {
        switch sacScale {
        case "hiking": return "Easy trail"
        case "mountain_hiking": return "Mountain trail"
        case "demanding_mountain_hiking": return "Demanding"
        case "alpine_hiking": return "Alpine"
        case "difficult_alpine_hiking": return "Difficult alpine"
        default: return highway == "track" ? "Track" : "Trail"
        }
    }

    var sceneColor: SIMD4<Float> {
        if let sacScale {
            switch sacScale {
            case "hiking": return SIMD4(0.28, 0.82, 0.47, 1)
            case "mountain_hiking": return SIMD4(0.98, 0.62, 0.16, 1)
            case "demanding_mountain_hiking": return SIMD4(1.0, 0.34, 0.25, 1)
            default: return SIMD4(0.82, 0.31, 0.95, 1)
            }
        }

        switch highway {
        case "track": return SIMD4(0.74, 0.50, 0.28, 1)
        case "footway": return SIMD4(0.23, 0.74, 0.90, 1)
        case "bridleway": return SIMD4(0.67, 0.44, 0.88, 1)
        case "steps": return SIMD4(0.96, 0.82, 0.25, 1)
        default: return SIMD4(0.28, 0.82, 0.47, 1)
        }
    }

    static func length(of points: [TrailPoint]) -> Double {
        guard points.count > 1 else { return 0 }
        var distance = 0.0
        for index in 1..<points.count {
            distance += GeoMath.distanceMeters(from: points[index - 1].coordinate, to: points[index].coordinate)
        }
        return distance
    }
}
