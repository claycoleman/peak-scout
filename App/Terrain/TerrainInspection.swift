import Foundation
import CoreLocation

struct TerrainInspection {
    let coordinate: CLLocationCoordinate2D
    let elevationMeters: Float
    let slopeDegrees: Double

    var elevationFeet: Double {
        Double(elevationMeters) * 3.28084
    }
}
