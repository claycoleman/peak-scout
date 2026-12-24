import Foundation
import CoreLocation
import SceneKit
import UIKit
import simd

enum TerrainStyle {
    case standard
    case slope
}

enum TerrainMeshBuilder {
    private static let marginExtent = 1.0
    private static let textureMarginExtent = 0.25
    private static let atmosphericTextureCache: NSCache<UIImage, UIImage> = {
        let cache = NSCache<UIImage, UIImage>()
        cache.countLimit = 4
        return cache
    }()

    static func makeTerrainNode(patch: TerrainPatch, imagery: UIImage?, style: TerrainStyle = .standard) -> SCNNode {
        let gridSize = patch.gridSize
        let marginSteps = 10
        let centralValues = (0..<gridSize).map { Double($0) / Double(gridSize - 1) }
        let marginOffsets = (1...marginSteps).map { index in
            marginExtent * pow(Double(index) / Double(marginSteps), 1.9)
        }
        let uvAxisValues = marginOffsets.reversed().map { -$0 } + centralValues + marginOffsets.map { 1 + $0 }
        let meshGridSize = uvAxisValues.count
        let effectiveImagery = style == .slope ? nil : imagery
        let sceneImagery = effectiveImagery.map { atmosphericTexture(for: $0) }
        let opacityMask = imagery.map { opacityTexture(for: $0) }
        var vertices = [SCNVector3]()
        var positions = [SIMD3<Float>]()
        var textureCoordinates = [CGPoint]()
        var indices = [UInt32]()

        vertices.reserveCapacity(meshGridSize * meshGridSize)
        positions.reserveCapacity(meshGridSize * meshGridSize)
        textureCoordinates.reserveCapacity(meshGridSize * meshGridSize)

        for row in 0..<meshGridSize {
            let v = uvAxisValues[row]
            for column in 0..<meshGridSize {
                let u = uvAxisValues[column]
                let position = meshPosition(for: patch, uv: SIMD2(u, v))
                positions.append(position)
                vertices.append(SCNVector3(position.x, position.y, position.z))
                let textureU = (u + textureMarginExtent) / (1 + textureMarginExtent * 2)
                let textureV = (v + textureMarginExtent) / (1 + textureMarginExtent * 2)
                textureCoordinates.append(CGPoint(x: textureU, y: 1 - textureV))
            }
        }

        func meshIndex(row: Int, column: Int) -> Int {
            row * meshGridSize + column
        }

        for row in 0..<(meshGridSize - 1) {
            for column in 0..<(meshGridSize - 1) {
                let a = meshIndex(row: row, column: column)
                let b = meshIndex(row: row + 1, column: column)
                let c = meshIndex(row: row, column: column + 1)
                let d = meshIndex(row: row + 1, column: column + 1)
                indices.append(contentsOf: [UInt32(a), UInt32(b), UInt32(c), UInt32(c), UInt32(b), UInt32(d)])
            }
        }

        var normalAccumulators = [SIMD3<Float>](repeating: .zero, count: positions.count)
        for index in stride(from: 0, to: indices.count, by: 3) {
            let a = Int(indices[index])
            let b = Int(indices[index + 1])
            let c = Int(indices[index + 2])
            let normal = cross(positions[b] - positions[a], positions[c] - positions[a])
            normalAccumulators[a] += normal
            normalAccumulators[b] += normal
            normalAccumulators[c] += normal
        }

        let normals = normalAccumulators.map { value -> SCNVector3 in
            let normalized = simd_normalize(value)
            return SCNVector3(normalized.x, normalized.y, normalized.z)
        }

        let colors = positions.indices.map { index -> SCNVector3 in
            let row = index / meshGridSize
            let column = index % meshGridSize
            let uv = SIMD2(uvAxisValues[column], uvAxisValues[row])
            let elevation = patch.elevation(atNormalizedUV: uv)
            let normalizedElevation = patch.reliefMeters > 1 ? Double((elevation - patch.minimumElevation) / patch.reliefMeters) : 0
            let normalY = max(0, min(1, Double(normalAccumulators[index].y / max(simd_length(normalAccumulators[index]), 0.0001))))
            let terrainTint = terrainColor(normalizedElevation: normalizedElevation, light: normalY)
            var baseColor = sceneImagery == nil ? terrainTint : SCNVector3(1, 1, 1)
            if style == .slope {
                baseColor = slopeColor(normalY: normalY)
            }
            let outsideU = max(0, -uv.x, uv.x - 1)
            let outsideV = max(0, -uv.y, uv.y - 1)
            let hazeAmount = Float(min(1, max(outsideU, outsideV) / 0.18))
            let hazeColor = SCNVector3(0.80, 0.89, 0.96)
            return SCNVector3(
                baseColor.x * (1 - hazeAmount) + hazeColor.x * hazeAmount,
                baseColor.y * (1 - hazeAmount) + hazeColor.y * hazeAmount,
                baseColor.z * (1 - hazeAmount) + hazeColor.z * hazeAmount
            )
        }

        var sources = [
            SCNGeometrySource(vertices: vertices),
            SCNGeometrySource(normals: normals),
            SCNGeometrySource(textureCoordinates: textureCoordinates)
        ]
        sources.append(makeColorSource(colors: colors))

        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.roughness.contents = NSNumber(value: 0.92)
        material.metalness.contents = NSNumber(value: 0)
        material.diffuse.contents = sceneImagery ?? UIColor.white
        if let opacityMask {
            material.transparent.contents = opacityMask
            material.transparent.wrapS = .clamp
            material.transparent.wrapT = .clamp
        }
        material.diffuse.wrapS = .clamp
        material.diffuse.wrapT = .clamp
        material.isDoubleSided = true
        geometry.materials = [material]

        let node = SCNNode(geometry: geometry)
        node.name = "terrain"
        return node
    }



    private static func meshPosition(for patch: TerrainPatch, uv: SIMD2<Double>) -> SIMD3<Float> {
        var position = patch.scenePosition(forNormalizedUV: uv)
        let outsideU = max(0, -uv.x, uv.x - 1)
        let outsideV = max(0, -uv.y, uv.y - 1)
        let outside = max(outsideU, outsideV)
        guard outside > 0 else { return position }

        let linearAmount = min(1, outside / 0.42)
        let smoothAmount = linearAmount * linearAmount * (3 - linearAmount * 2)
        let reliefWorld = Double(patch.reliefMeters) * patch.metersToWorldUnits * patch.verticalExaggeration
        position.y -= Float(reliefWorld * 0.35 * smoothAmount)
        return position
    }

    private static func atmosphericTexture(for imagery: UIImage) -> UIImage {
        if let cached = atmosphericTextureCache.object(forKey: imagery) {
            return cached
        }

        let coreFraction = CGFloat(1 / (1 + textureMarginExtent * 2))
        let canvasSize = CGSize(
            width: imagery.size.width / coreFraction,
            height: imagery.size.height / coreFraction
        )
        let coreRect = CGRect(
            x: (canvasSize.width - imagery.size.width) / 2,
            y: (canvasSize.height - imagery.size.height) / 2,
            width: imagery.size.width,
            height: imagery.size.height
        )
        let haze = UIColor(red: 0.80, green: 0.89, blue: 0.96, alpha: 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        let texture = renderer.image { rendererContext in
            let context = rendererContext.cgContext
            context.setFillColor(haze.cgColor)
            context.fill(CGRect(origin: .zero, size: canvasSize))
            imagery.draw(in: coreRect)

            func overlayGradient(in rect: CGRect, start: CGPoint, end: CGPoint) {
                let colors = [haze.withAlphaComponent(0).cgColor, haze.cgColor] as CFArray
                guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) else { return }
                context.saveGState()
                context.clip(to: rect)
                context.drawLinearGradient(gradient, start: start, end: end, options: [])
                context.restoreGState()
            }

            let left = coreRect.minX
            let right = coreRect.maxX
            let top = coreRect.minY
            let bottom = coreRect.maxY
            let fadeInset = max(80, imagery.size.width * 0.18)
            overlayGradient(
                in: CGRect(x: 0, y: 0, width: left + fadeInset, height: canvasSize.height),
                start: CGPoint(x: left + fadeInset, y: 0),
                end: CGPoint(x: 0, y: 0)
            )
            overlayGradient(
                in: CGRect(x: right - fadeInset, y: 0, width: canvasSize.width - right + fadeInset, height: canvasSize.height),
                start: CGPoint(x: right - fadeInset, y: 0),
                end: CGPoint(x: canvasSize.width, y: 0)
            )
            overlayGradient(
                in: CGRect(x: 0, y: 0, width: canvasSize.width, height: top + fadeInset),
                start: CGPoint(x: 0, y: top + fadeInset),
                end: CGPoint(x: 0, y: 0)
            )
            overlayGradient(
                in: CGRect(x: 0, y: bottom - fadeInset, width: canvasSize.width, height: canvasSize.height - bottom + fadeInset),
                start: CGPoint(x: 0, y: bottom - fadeInset),
                end: CGPoint(x: 0, y: canvasSize.height)
            )
        }
        atmosphericTextureCache.setObject(texture, forKey: imagery)
        return texture
    }


    private static func opacityTexture(for imagery: UIImage) -> UIImage {
        opacityTextureShared
    }

    private static let opacityTextureShared: UIImage = {
        let width = 512
        let height = 512
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let fadeWidth = Double(width) * 0.44
        let fadeHeight = Double(height) * 0.44

        for row in 0..<height {
            let y = Double(row)
            let alphaY = min(1, y / fadeHeight, Double(height - 1 - row) / fadeHeight)
            for column in 0..<width {
                let x = Double(column)
                let alphaX = min(1, x / fadeWidth, Double(width - 1 - column) / fadeWidth)
                let alpha = UInt8(max(0, min(alphaX, alphaY)) * 255)
                let offset = (row * width + column) * 4
                pixels[offset] = alpha
                pixels[offset + 1] = alpha
                pixels[offset + 2] = alpha
                pixels[offset + 3] = alpha
            }
        }

        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                width: width,
                height: height,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return UIImage()
        }

        return UIImage(cgImage: image)
    }()

    static func makePeaksNode(patch: TerrainPatch, peaks: [Peak]) -> SCNNode {
        let container = SCNNode()
        container.name = "peaks"
        let visible = peaks.filter { patch.contains($0.coordinate) }.prefix(14)
        for peak in visible {
            guard let position = patch.scenePosition(for: peak.coordinate) else { continue }
            let node = SCNNode()
            node.position = SCNVector3(position.x, position.y + 2.1, position.z)

            let markerGeometry = SCNSphere(radius: 0.32)
            markerGeometry.segmentCount = 12
            let markerMaterial = SCNMaterial()
            markerMaterial.lightingModel = .constant
            markerMaterial.diffuse.contents = UIColor.white
            markerGeometry.materials = [markerMaterial]
            let marker = SCNNode(geometry: markerGeometry)
            marker.position = SCNVector3(0, -1.55, 0)
            node.addChildNode(marker)

            let labelImage = peakLabelImage(name: peak.name, elevationMeters: peak.elevationMeters)
            let aspect = labelImage.size.width / max(labelImage.size.height, 1)
            let planeHeight: CGFloat = 1.75
            let plane = SCNPlane(width: planeHeight * aspect, height: planeHeight)
            let labelMaterial = SCNMaterial()
            labelMaterial.lightingModel = .constant
            labelMaterial.diffuse.contents = labelImage
            labelMaterial.isDoubleSided = true
            plane.materials = [labelMaterial]
            let label = SCNNode(geometry: plane)
            node.addChildNode(label)

            let billboard = SCNBillboardConstraint()
            billboard.freeAxes = .all
            node.constraints = [billboard]
            container.addChildNode(node)
        }
        return container
    }

    private static func peakLabelImage(name: String, elevationMeters: Double?) -> UIImage {
        let text: String
        if let elevationMeters {
            let feet = Int((elevationMeters * 3.28084).rounded())
            text = "\(name) · \(feet.formatted()) ft"
        } else {
            text = name
        }
        let font = UIFont.systemFont(ofSize: 42, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white
        ]
        let textSize = (text as NSString).size(withAttributes: attributes)
        let horizontalPadding: CGFloat = 30
        let verticalPadding: CGFloat = 16
        let canvas = CGSize(
            width: ceil(textSize.width + horizontalPadding * 2),
            height: ceil(textSize.height + verticalPadding * 2)
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: canvas, format: format)
        return renderer.image { rendererContext in
            let context = rendererContext.cgContext
            let backgroundRect = CGRect(origin: .zero, size: canvas)
            let path = UIBezierPath(roundedRect: backgroundRect.insetBy(dx: 1, dy: 1), cornerRadius: canvas.height / 2.6)
            context.saveGState()
            context.addPath(path.cgPath)
            context.setFillColor(UIColor(red: 0.05, green: 0.12, blue: 0.22, alpha: 0.78).cgColor)
            context.fillPath()
            context.restoreGState()
            (text as NSString).draw(
                at: CGPoint(x: horizontalPadding, y: verticalPadding),
                withAttributes: attributes
            )
        }
    }

    static func makeTrailsNode(patch: TerrainPatch, trails: [Trail], selectedTrailID: String?) -> SCNNode {
        var vertices = [SCNVector3]()
        var colors = [SCNVector3]()
        var indices = [UInt32]()

        for trail in trails {
            let selected = trail.id == selectedTrailID
            let color = selected ? SIMD4<Float>(1.0, 0.68, 0.12, 1) : trail.sceneColor
            for segment in clippedSegments(trail: trail, patch: patch) {
                appendRibbon(
                    points: segment,
                    color: color,
                    width: selected ? 0.24 : 0.13,
                    heightOffset: selected ? 0.18 : 0.13,
                    vertices: &vertices,
                    colors: &colors,
                    indices: &indices
                )
            }
        }

        guard !vertices.isEmpty else {
            let node = SCNNode()
            node.name = "trails"
            return node
        }

        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), makeColorSource(colors: colors)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = UIColor.white
        material.isDoubleSided = true
        geometry.materials = [material]

        let node = SCNNode(geometry: geometry)
        node.name = "trails"
        return node
    }

    static func makeImportedRouteNode(patch: TerrainPatch, route: ImportedRoute) -> SCNNode {
        var vertices = [SCNVector3]()
        var colors = [SCNVector3]()
        var indices = [UInt32]()

        for segment in route.segments {
            let positions = segment.compactMap { patch.scenePosition(for: $0.coordinate) }
            appendRibbon(
                points: positions,
                color: SIMD4(1.0, 0.42, 0.18, 1),
                width: 0.23,
                heightOffset: 0.2,
                vertices: &vertices,
                colors: &colors,
                indices: &indices
            )
        }

        let container = SCNNode()
        container.name = "imported-route"
        guard !vertices.isEmpty else { return container }

        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), makeColorSource(colors: colors)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        geometry.materials = [material]
        container.addChildNode(SCNNode(geometry: geometry))

        if let start = route.segments.first?.first, let position = patch.scenePosition(for: start.coordinate) {
            let marker = makeMarker(color: UIColor.systemGreen, radius: 0.52)
            marker.position = SCNVector3(position.x, position.y + 0.48, position.z)
            container.addChildNode(marker)
        }
        if let end = route.segments.last?.last, let position = patch.scenePosition(for: end.coordinate) {
            let marker = makeMarker(color: UIColor.systemRed, radius: 0.52)
            marker.position = SCNVector3(position.x, position.y + 0.48, position.z)
            container.addChildNode(marker)
        }
        return container
    }

    static func makeTrackedRouteNode(patch: TerrainPatch, coordinates: [CLLocationCoordinate2D]) -> SCNNode {
        var vertices = [SCNVector3]()
        var colors = [SCNVector3]()
        var indices = [UInt32]()
        let positions = coordinates.compactMap { patch.scenePosition(for: $0) }
        appendRibbon(
            points: positions,
            color: SIMD4(0.12, 0.72, 1, 1),
            width: 0.18,
            heightOffset: 0.2,
            vertices: &vertices,
            colors: &colors,
            indices: &indices
        )

        guard !vertices.isEmpty else { return SCNNode() }
        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), makeColorSource(colors: colors)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    static func makeRouteRibbon(coordinates: [CLLocationCoordinate2D], patch: TerrainPatch, color: UIColor, width: Float = 0.18) -> SCNNode? {
        var vertices = [SCNVector3]()
        var colors = [SCNVector3]()
        var indices = [UInt32]()
        let positions = coordinates.compactMap { patch.scenePosition(for: $0) }
        guard positions.count > 1 else { return nil }

        var red: CGFloat = 1
        var green: CGFloat = 1
        var blue: CGFloat = 1
        var alpha: CGFloat = 1
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        appendRibbon(
            points: positions,
            color: SIMD4(Float(red), Float(green), Float(blue), Float(alpha)),
            width: width,
            heightOffset: 0.2,
            vertices: &vertices,
            colors: &colors,
            indices: &indices
        )
        guard !vertices.isEmpty else { return nil }

        let geometry = SCNGeometry(
            sources: [SCNGeometrySource(vertices: vertices), makeColorSource(colors: colors)],
            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)]
        )
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.isDoubleSided = true
        geometry.materials = [material]
        return SCNNode(geometry: geometry)
    }

    static func makeMarker(color: UIColor, radius: CGFloat = 0.65) -> SCNNode {
        let sphere = SCNSphere(radius: radius)
        sphere.segmentCount = 24
        sphere.firstMaterial?.lightingModel = .constant
        sphere.firstMaterial?.diffuse.contents = color
        sphere.firstMaterial?.emission.contents = color.withAlphaComponent(0.5)
        return SCNNode(geometry: sphere)
    }

    private static func clippedSegments(trail: Trail, patch: TerrainPatch) -> [[SIMD3<Float>]] {
        var segments: [[SIMD3<Float>]] = []
        var current: [SIMD3<Float>] = []

        func finishCurrent() {
            if current.count > 1 {
                segments.append(decimated(current, maximumCount: 700))
            }
            current.removeAll(keepingCapacity: true)
        }

        for point in trail.points {
            if let position = patch.scenePosition(for: point.coordinate) {
                current.append(position)
            } else {
                finishCurrent()
            }
        }
        finishCurrent()
        return segments
    }

    private static func decimated(_ points: [SIMD3<Float>], maximumCount: Int) -> [SIMD3<Float>] {
        guard points.count > maximumCount else { return points }
        let strideLength = Int(ceil(Double(points.count) / Double(maximumCount)))
        var result = Swift.stride(from: 0, to: points.count, by: strideLength).map { points[$0] }
        if result.last != points.last, let last = points.last {
            result.append(last)
        }
        return result
    }

    private static func appendRibbon(
        points: [SIMD3<Float>],
        color: SIMD4<Float>,
        width: Float,
        heightOffset: Float,
        vertices: inout [SCNVector3],
        colors: inout [SCNVector3],
        indices: inout [UInt32]
    ) {
        guard points.count > 1 else { return }
        let baseIndex = UInt32(vertices.count)
        let colorVector = SCNVector3(color.x, color.y, color.z)

        for index in 0..<points.count {
            let previous = points[max(0, index - 1)]
            let next = points[min(points.count - 1, index + 1)]
            var direction = next - previous
            direction.y = 0
            if simd_length(direction) < 0.0001 {
                direction = SIMD3(1, 0, 0)
            } else {
                direction = simd_normalize(direction)
            }
            let perpendicular = SIMD3(-direction.z, 0, direction.x) * width
            let center = points[index] + SIMD3(0, heightOffset, 0)
            let left = center - perpendicular
            let right = center + perpendicular
            vertices.append(SCNVector3(left.x, left.y, left.z))
            vertices.append(SCNVector3(right.x, right.y, right.z))
            colors.append(colorVector)
            colors.append(colorVector)
        }

        for index in 0..<(points.count - 1) {
            let a = baseIndex + UInt32(index * 2)
            let b = a + 1
            let c = a + 2
            let d = a + 3
            indices.append(contentsOf: [a, b, c, c, b, d])
        }
    }

    private static func makeColorSource(colors: [SCNVector3]) -> SCNGeometrySource {
        var components = [Float]()
        components.reserveCapacity(colors.count * 4)
        for color in colors {
            components.append(Float(color.x))
            components.append(Float(color.y))
            components.append(Float(color.z))
            components.append(1)
        }
        let data = components.withUnsafeBytes { Data($0) }
        return SCNGeometrySource(
            data: data,
            semantic: .color,
            vectorCount: colors.count,
            usesFloatComponents: true,
            componentsPerVector: 4,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<Float>.size * 4
        )
    }

    private static func slopeColor(normalY: Double) -> SCNVector3 {
        let clampedY = max(-1, min(1, normalY))
        let slopeDegrees = acos(clampedY) * 180 / .pi
        let red: Float
        let green: Float
        let blue: Float
        switch slopeDegrees {
        case ..<12:
            red = 0.30; green = 0.78; blue = 0.42
        case ..<22:
            red = 0.62; green = 0.82; blue = 0.30
        case ..<32:
            red = 0.96; green = 0.80; blue = 0.22
        case ..<42:
            red = 0.98; green = 0.52; blue = 0.18
        default:
            red = 0.92; green = 0.22; blue = 0.22
        }
        let shading = Float(0.72 + 0.28 * normalY)
        return SCNVector3(red * shading, green * shading, blue * shading)
    }

    private static func terrainColor(normalizedElevation: Double, light: Double) -> SCNVector3 {
        let low = SIMD3<Double>(0.12, 0.34, 0.20)
        let grass = SIMD3<Double>(0.25, 0.52, 0.27)
        let rock = SIMD3<Double>(0.48, 0.42, 0.35)
        let snow = SIMD3<Double>(0.88, 0.91, 0.90)

        var color: SIMD3<Double>
        switch normalizedElevation {
        case ..<0.38:
            color = mix(low, grass, amount: normalizedElevation / 0.38)
        case ..<0.68:
            color = mix(grass, rock, amount: (normalizedElevation - 0.38) / 0.30)
        case ..<0.88:
            color = mix(rock, snow, amount: (normalizedElevation - 0.68) / 0.20)
        default:
            color = snow
        }

        let shade = 0.58 + light * 0.42
        color *= shade
        return SCNVector3(Float(color.x), Float(color.y), Float(color.z))
    }

    private static func mix(_ a: SIMD3<Double>, _ b: SIMD3<Double>, amount: Double) -> SIMD3<Double> {
        a + (b - a) * max(0, min(1, amount))
    }
}
