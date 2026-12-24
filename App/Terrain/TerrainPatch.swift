import Foundation
import CoreLocation
import simd

struct TerrainPatch {
    let id = UUID()
    let center: CLLocationCoordinate2D
    let zoom: Int
    let gridSize: Int
    let tileX0: Int
    let tileY0: Int
    let tileCount: Int
    let west: Double
    let east: Double
    let south: Double
    let north: Double
    let elevations: [Float]
    let minimumElevation: Float
    let maximumElevation: Float
    let meanElevation: Float
    let horizontalSpanMeters: Double

    let worldSize: Double = 100
    let verticalExaggeration: Double = 1.35

    var reliefMeters: Float {
        maximumElevation - minimumElevation
    }

    var metersToWorldUnits: Double {
        worldSize / horizontalSpanMeters
    }

    func index(row: Int, column: Int) -> Int {
        row * gridSize + column
    }

    func contains(_ coordinate: CLLocationCoordinate2D) -> Bool {
        coordinate.latitude >= south && coordinate.latitude <= north && coordinate.longitude >= west && coordinate.longitude <= east
    }

    func normalizedUV(for coordinate: CLLocationCoordinate2D) -> SIMD2<Double>? {
        guard contains(coordinate) else { return nil }
        let x = GeoMath.globalPixelX(longitude: coordinate.longitude, zoom: zoom)
        let y = GeoMath.globalPixelY(latitude: coordinate.latitude, zoom: zoom)
        let originX = Double(tileX0) * GeoMath.tileSize
        let originY = Double(tileY0) * GeoMath.tileSize
        let span = Double(tileCount) * GeoMath.tileSize
        return SIMD2((x - originX) / span, (y - originY) / span)
    }

    func coordinate(forNormalizedUV uv: SIMD2<Double>) -> CLLocationCoordinate2D {
        let originX = Double(tileX0) * GeoMath.tileSize
        let originY = Double(tileY0) * GeoMath.tileSize
        let span = Double(tileCount) * GeoMath.tileSize
        return CLLocationCoordinate2D(
            latitude: GeoMath.latitude(globalPixelY: originY + uv.y * span, zoom: zoom),
            longitude: GeoMath.longitude(globalPixelX: originX + uv.x * span, zoom: zoom)
        )
    }

    func elevation(atNormalizedUV uv: SIMD2<Double>) -> Float {
        let clampedX = max(0, min(1, uv.x)) * Double(gridSize - 1)
        let clampedY = max(0, min(1, uv.y)) * Double(gridSize - 1)
        let x0 = Int(floor(clampedX))
        let y0 = Int(floor(clampedY))
        let x1 = min(gridSize - 1, x0 + 1)
        let y1 = min(gridSize - 1, y0 + 1)
        let tx = Float(clampedX - Double(x0))
        let ty = Float(clampedY - Double(y0))

        let a = elevations[index(row: y0, column: x0)]
        let b = elevations[index(row: y0, column: x1)]
        let c = elevations[index(row: y1, column: x0)]
        let d = elevations[index(row: y1, column: x1)]
        let top = a + (b - a) * tx
        let bottom = c + (d - c) * tx
        return top + (bottom - top) * ty
    }

    func verticalWorldPosition(elevation: Float) -> Double {
        Double(elevation - meanElevation) * metersToWorldUnits * verticalExaggeration
    }

    func scenePosition(for coordinate: CLLocationCoordinate2D) -> SIMD3<Float>? {
        guard let uv = normalizedUV(for: coordinate) else { return nil }
        return scenePosition(forNormalizedUV: uv)
    }

    func scenePosition(forNormalizedUV uv: SIMD2<Double>) -> SIMD3<Float> {
        let elevation = elevation(atNormalizedUV: uv)
        return SIMD3(
            Float((uv.x - 0.5) * worldSize),
            Float(verticalWorldPosition(elevation: elevation)),
            Float((uv.y - 0.5) * worldSize)
        )
    }

    func normalizedUV(forSceneX x: Float, z: Float) -> SIMD2<Double> {
        SIMD2(
            Double(x) / worldSize + 0.5,
            Double(z) / worldSize + 0.5
        )
    }

    func slopeDegrees(atNormalizedUV uv: SIMD2<Double>) -> Double {
        let epsilon = 1.0 / Double(gridSize - 1)
        let left = elevation(atNormalizedUV: SIMD2(max(0, uv.x - epsilon), uv.y))
        let right = elevation(atNormalizedUV: SIMD2(min(1, uv.x + epsilon), uv.y))
        let up = elevation(atNormalizedUV: SIMD2(uv.x, max(0, uv.y - epsilon)))
        let down = elevation(atNormalizedUV: SIMD2(uv.x, min(1, uv.y + epsilon)))
        let sampleWidthMeters = horizontalSpanMeters / Double(gridSize - 1)
        let dx = Double(right - left) / max(sampleWidthMeters * 2, 1)
        let dy = Double(down - up) / max(sampleWidthMeters * 2, 1)
        return atan(sqrt(dx * dx + dy * dy)) * 180 / .pi
    }
}
