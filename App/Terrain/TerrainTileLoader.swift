import Foundation
import CoreLocation
import UIKit
import ImageIO

enum TerrainDataError: LocalizedError {
    case invalidTile
    case invalidResponse
    case missingTile(Int, Int)

    var errorDescription: String? {
        switch self {
        case .invalidTile:
            return "The terrain tile could not be decoded."
        case .invalidResponse:
            return "The terrain service returned an invalid response."
        case .missingTile(let x, let y):
            return "Terrain tile \(x), \(y) is unavailable."
        }
    }
}

struct TilePixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    init(data: Data) throws {
        guard let image = UIImage(data: data), let cgImage = image.cgImage else {
            throw TerrainDataError.invalidTile
        }

        width = cgImage.width
        height = cgImage.height
        let decodedWidth = cgImage.width
        let decodedHeight = cgImage.height
        var decoded = [UInt8](repeating: 0, count: decodedWidth * decodedHeight * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue

        try decoded.withUnsafeMutableBytes { pointer in
            guard let baseAddress = pointer.baseAddress,
                  let context = CGContext(
                    data: baseAddress,
                    width: decodedWidth,
                    height: decodedHeight,
                    bitsPerComponent: 8,
                    bytesPerRow: decodedWidth * 4,
                    space: colorSpace,
                    bitmapInfo: bitmapInfo
                  ) else {
                throw TerrainDataError.invalidTile
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: decodedWidth, height: decodedHeight))
        }

        bytes = decoded
    }

    func elevation(x: Int, y: Int) -> Float {
        let clampedX = max(0, min(width - 1, x))
        let clampedY = max(0, min(height - 1, y))
        let offset = (clampedY * width + clampedX) * 4
        let red = Float(bytes[offset])
        let green = Float(bytes[offset + 1])
        let blue = Float(bytes[offset + 2])
        return red * 256 + green + blue / 256 - 32_768
    }
}

actor TerrainTileLoader {
    static let shared = TerrainTileLoader()

    private var tileCache: [String: TilePixels] = [:]
    private let session = URLSession.shared

    func loadPatch(center: CLLocationCoordinate2D, zoom: Int = 12, radius: Int = 1, gridSize: Int = 113) async throws -> TerrainPatch {
        let centerTileX = GeoMath.tileX(longitude: center.longitude, zoom: zoom)
        let centerTileY = GeoMath.tileY(latitude: center.latitude, zoom: zoom)
        let tileX0 = centerTileX - radius
        let tileY0 = centerTileY - radius
        let tileCount = radius * 2 + 1
        let maximumTile = Int(GeoMath.scale(atZoom: zoom)) - 1

        guard tileX0 >= 0, tileY0 >= 0, tileX0 + tileCount - 1 <= maximumTile, tileY0 + tileCount - 1 <= maximumTile else {
            throw TerrainDataError.invalidResponse
        }

        var tiles: [Int: TilePixels] = [:]
        try await withThrowingTaskGroup(of: (Int, TilePixels).self) { group in
            for row in 0..<tileCount {
                for column in 0..<tileCount {
                    let x = tileX0 + column
                    let y = tileY0 + row
                    let index = row * tileCount + column
                    group.addTask {
                        let tile = try await self.tile(zoom: zoom, x: x, y: y)
                        return (index, tile)
                    }
                }
            }

            for try await (index, tile) in group {
                tiles[index] = tile
            }
        }

        guard tiles.count == tileCount * tileCount else {
            throw TerrainDataError.missingTile(tileX0, tileY0)
        }

        let mosaicPixels = tileCount * Int(GeoMath.tileSize)
        var elevations = [Float]()
        elevations.reserveCapacity(gridSize * gridSize)

        func mosaicElevation(pixelX: Int, pixelY: Int) -> Float {
            let clampedX = max(0, min(mosaicPixels - 1, pixelX))
            let clampedY = max(0, min(mosaicPixels - 1, pixelY))
            let localTileX = clampedX / Int(GeoMath.tileSize)
            let localTileY = clampedY / Int(GeoMath.tileSize)
            let tileIndex = localTileY * tileCount + localTileX
            guard let tile = tiles[tileIndex] else { return 0 }
            return tile.elevation(
                x: clampedX % Int(GeoMath.tileSize),
                y: clampedY % Int(GeoMath.tileSize)
            )
        }

        func sampleMosaic(x: Double, y: Double) -> Float {
            let clampedX = max(0, min(Double(mosaicPixels - 1), x))
            let clampedY = max(0, min(Double(mosaicPixels - 1), y))
            let x0 = Int(floor(clampedX))
            let y0 = Int(floor(clampedY))
            let x1 = min(mosaicPixels - 1, x0 + 1)
            let y1 = min(mosaicPixels - 1, y0 + 1)
            let tx = Float(clampedX - Double(x0))
            let ty = Float(clampedY - Double(y0))
            let a = mosaicElevation(pixelX: x0, pixelY: y0)
            let b = mosaicElevation(pixelX: x1, pixelY: y0)
            let c = mosaicElevation(pixelX: x0, pixelY: y1)
            let d = mosaicElevation(pixelX: x1, pixelY: y1)
            let top = a + (b - a) * tx
            let bottom = c + (d - c) * tx
            return top + (bottom - top) * ty
        }

        for row in 0..<gridSize {
            let y = Double(row) / Double(gridSize - 1) * Double(mosaicPixels - 1)
            for column in 0..<gridSize {
                let x = Double(column) / Double(gridSize - 1) * Double(mosaicPixels - 1)
                elevations.append(sampleMosaic(x: x, y: y))
            }
        }

        let minimum = elevations.min() ?? 0
        let maximum = elevations.max() ?? 0
        let mean = elevations.reduce(0, +) / Float(max(elevations.count, 1))
        let west = GeoMath.tileLongitude(x: tileX0, zoom: zoom)
        let east = GeoMath.tileLongitude(x: tileX0 + tileCount, zoom: zoom)
        let north = GeoMath.tileLatitude(y: tileY0, zoom: zoom)
        let south = GeoMath.tileLatitude(y: tileY0 + tileCount, zoom: zoom)
        let spanMeters = GeoMath.metersPerPixel(latitude: center.latitude, zoom: zoom) * Double(mosaicPixels)

        return TerrainPatch(
            center: center,
            zoom: zoom,
            gridSize: gridSize,
            tileX0: tileX0,
            tileY0: tileY0,
            tileCount: tileCount,
            west: west,
            east: east,
            south: south,
            north: north,
            elevations: elevations,
            minimumElevation: minimum,
            maximumElevation: maximum,
            meanElevation: mean,
            horizontalSpanMeters: spanMeters
        )
    }

    func warmTile(zoom: Int, x: Int, y: Int) async throws {
        _ = try await tile(zoom: zoom, x: x, y: y)
    }

    private func tile(zoom: Int, x: Int, y: Int) async throws -> TilePixels {
        let key = "\(zoom)/\(x)/\(y)"
        if let cached = tileCache[key] {
            return cached
        }
        if let diskData = DiskDataCache.data(forKey: key, namespace: "elevation-tiles"),
           let diskTile = try? TilePixels(data: diskData) {
            tileCache[key] = diskTile
            return diskTile
        }

        guard let url = URL(string: "https://elevation-tiles-prod.s3.amazonaws.com/terrarium/\(zoom)/\(x)/\(y).png") else {
            throw TerrainDataError.invalidResponse
        }

        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
            throw TerrainDataError.invalidResponse
        }

        DiskDataCache.store(data, forKey: key, namespace: "elevation-tiles")
        let tile = try TilePixels(data: data)
        if tileCache.count > 90 {
            tileCache.removeAll(keepingCapacity: true)
        }
        tileCache[key] = tile
        return tile
    }
}

actor TerrainImageryLoader {
    static let shared = TerrainImageryLoader()

    private var cache: [String: UIImage] = [:]
    private var imageTileCache: [String: UIImage] = [:]
    private let session = URLSession.shared

    func texture(tileX0: Int, tileY0: Int, tileCount: Int, zoom: Int) async throws -> UIImage {
        let key = "\(zoom)/\(tileX0)/\(tileY0)/\(tileCount)"
        if let cached = cache[key] {
            return cached
        }

        var images: [Int: UIImage] = [:]
        await withTaskGroup(of: (Int, UIImage?).self) { group in
            for row in 0..<tileCount {
                for column in 0..<tileCount {
                    let x = tileX0 + column
                    let y = tileY0 + row
                    let index = row * tileCount + column
                    group.addTask {
                        if let image = try? await self.imageTile(zoom: zoom, x: x, y: y) {
                            return (index, image)
                        }
                        try? await Task.sleep(nanoseconds: 800_000_000)
                        return (index, try? await self.imageTile(zoom: zoom, x: x, y: y))
                    }
                }
            }
            for await (index, image) in group {
                if let image {
                    images[index] = image
                }
            }
        }

        if images.isEmpty {
            throw TerrainDataError.invalidResponse
        }

        let tileSide = Int(GeoMath.tileSize)
        let mosaicSide = CGFloat(tileCount * tileSide)
        let outputSide = min(mosaicSide, 1_024)
        let drawScale = outputSide / mosaicSide
        let size = CGSize(width: outputSide, height: outputSide)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let texture = renderer.image { _ in
            for row in 0..<tileCount {
                for column in 0..<tileCount {
                    let index = row * tileCount + column
                    let rect = CGRect(
                        x: CGFloat(column * tileSide) * drawScale,
                        y: CGFloat(row * tileSide) * drawScale,
                        width: CGFloat(tileSide) * drawScale,
                        height: CGFloat(tileSide) * drawScale
                    )
                    images[index]?.draw(in: rect)
                }
            }
        }

        if images.count == tileCount * tileCount {
            if cache.count > 12 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = texture
        }
        return texture
    }

    func warmTile(zoom: Int, x: Int, y: Int) async throws {
        _ = try await imageTile(zoom: zoom, x: x, y: y)
    }

    private func imageTile(zoom: Int, x: Int, y: Int) async throws -> UIImage {
        let key = "\(zoom)/\(x)/\(y)"
        if let cached = imageTileCache[key] {
            return cached
        }
        if let diskData = DiskDataCache.data(forKey: key, namespace: "imagery-tiles"),
           let diskImage = UIImage(data: diskData) {
            imageTileCache[key] = diskImage
            return diskImage
        }

        guard let url = URL(string: "https://services.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/\(zoom)/\(y)/\(x)") else {
            throw TerrainDataError.invalidResponse
        }
        let (data, response) = try await session.data(from: url)
        guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode), let image = UIImage(data: data) else {
            throw TerrainDataError.invalidTile
        }
        DiskDataCache.store(data, forKey: key, namespace: "imagery-tiles")
        if imageTileCache.count > 140 {
            imageTileCache.removeAll(keepingCapacity: true)
        }
        imageTileCache[key] = image
        return image
    }
}
