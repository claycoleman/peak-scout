import SwiftUI
import SceneKit
import CoreLocation
import simd

struct TerrainSceneView: UIViewRepresentable {
    let patch: TerrainPatch?
    let imagery: UIImage?
    let trails: [Trail]
    let peaks: [Peak]
    let importedRoute: ImportedRoute?
    let selectedTrailID: String?
    let userCoordinate: CLLocationCoordinate2D?
    let routeFocusCoordinate: CLLocationCoordinate2D?
    let trackedCoordinates: [CLLocationCoordinate2D]
    let routeBuilderCoordinates: [CLLocationCoordinate2D]
    let inspection: TerrainInspection?
    let slopeShadingEnabled: Bool
    let sceneRevision: Int
    let positionRevision: Int
    let cameraResetRevision: Int
    let recenteringEnabled: Bool
    let onInspect: (TerrainInspection) -> Void
    let onRecenter: (CLLocationCoordinate2D) -> Void
    let onPrefetch: (CLLocationCoordinate2D) -> Void
    let onLevelOfDetail: (CLLocationCoordinate2D, Int) -> Void
    let onCameraAzimuth: (Double) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onInspect: onInspect, onRecenter: onRecenter, onPrefetch: onPrefetch, onLevelOfDetail: onLevelOfDetail, onCameraAzimuth: onCameraAzimuth)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.scene
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = false
        view.backgroundColor = UIColor(red: 0.48, green: 0.69, blue: 0.90, alpha: 1)
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.isPlaying = true

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)

        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        view.addGestureRecognizer(pan)

        let tilt = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTilt(_:)))
        tilt.minimumNumberOfTouches = 2
        tilt.maximumNumberOfTouches = 2
        tilt.delegate = context.coordinator
        view.addGestureRecognizer(tilt)

        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.delegate = context.coordinator
        view.addGestureRecognizer(pinch)

        let rotation = UIRotationGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleRotation(_:)))
        rotation.delegate = context.coordinator
        view.addGestureRecognizer(rotation)

        context.coordinator.sceneView = view
        context.coordinator.configureSceneIfNeeded()
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        context.coordinator.recenteringEnabled = recenteringEnabled
        if cameraResetRevision != context.coordinator.lastCameraResetRevision {
            context.coordinator.lastCameraResetRevision = cameraResetRevision
            context.coordinator.resetCamera()
        }
        if sceneRevision != context.coordinator.lastRevision {
            context.coordinator.lastRevision = sceneRevision
            context.coordinator.rebuildContent(
                patch: patch,
                imagery: imagery,
                slopeShadingEnabled: slopeShadingEnabled,
                trails: trails,
                peaks: peaks,
                importedRoute: importedRoute,
                selectedTrailID: selectedTrailID,
                userCoordinate: userCoordinate,
                routeFocusCoordinate: routeFocusCoordinate,
                trackedCoordinates: trackedCoordinates,
                routeBuilderCoordinates: routeBuilderCoordinates,
                inspection: inspection
            )
            context.coordinator.lastPositionRevision = positionRevision
        } else if positionRevision != context.coordinator.lastPositionRevision {
            context.coordinator.lastPositionRevision = positionRevision
            context.coordinator.rebuildPositionNodes(
                patch: patch,
                userCoordinate: userCoordinate,
                routeFocusCoordinate: routeFocusCoordinate,
                trackedCoordinates: trackedCoordinates,
                routeBuilderCoordinates: routeBuilderCoordinates
            )
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let scene = SCNScene()
        weak var sceneView: SCNView?
        var lastRevision = -1
        var lastPositionRevision = -1
        var lastCameraResetRevision = -1
        var onInspect: (TerrainInspection) -> Void
        var onRecenter: (CLLocationCoordinate2D) -> Void
        var onPrefetch: (CLLocationCoordinate2D) -> Void
        var onLevelOfDetail: (CLLocationCoordinate2D, Int) -> Void
        var onCameraAzimuth: (Double) -> Void
        var recenteringEnabled = true
        private var lastReportedAzimuth: Double = 0

        private let contentNode = SCNNode()
        private let cameraNode = SCNNode()
        private let targetNode = SCNNode()
        private let skyNode = SCNNode()
        private var configured = false
        private var cameraTarget = SIMD3<Float>(0, 0, 0)
        private var cameraDistance = 117.0
        private var cameraAzimuth = 0.0
        private var cameraElevationAngle = atan2(67.0, 96.0)
        private var pendingRecenterCoordinate: CLLocationCoordinate2D?
        private var recenterTriggerTarget = SIMD3<Float>(0, 0, 0)
        private var renderedMetersToWorldUnits: Double?
        private var lastDetailRequestTime: TimeInterval = 0

        init(onInspect: @escaping (TerrainInspection) -> Void, onRecenter: @escaping (CLLocationCoordinate2D) -> Void, onPrefetch: @escaping (CLLocationCoordinate2D) -> Void, onLevelOfDetail: @escaping (CLLocationCoordinate2D, Int) -> Void, onCameraAzimuth: @escaping (Double) -> Void) {
            self.onInspect = onInspect
            self.onRecenter = onRecenter
            self.onPrefetch = onPrefetch
            self.onLevelOfDetail = onLevelOfDetail
            self.onCameraAzimuth = onCameraAzimuth
        }

        func configureSceneIfNeeded() {
            guard !configured else { return }
            configured = true

            scene.background.contents = AtmosphereTexture.sky
            scene.fogStartDistance = 96
            scene.fogEndDistance = 220
            scene.fogColor = UIColor(red: 0.80, green: 0.89, blue: 0.96, alpha: 1)

            targetNode.position = SCNVector3(0, 0, 0)
            scene.rootNode.addChildNode(targetNode)

            let camera = SCNCamera()
            camera.fieldOfView = 54
            camera.zNear = 0.1
            camera.zFar = 1_000
            cameraNode.camera = camera
            let lookAt = SCNLookAtConstraint(target: targetNode)
            lookAt.isGimbalLockEnabled = true
            cameraNode.constraints = [lookAt]
            scene.rootNode.addChildNode(cameraNode)
            sceneView?.pointOfView = cameraNode


            let skySphere = SCNSphere(radius: 100)
            skySphere.segmentCount = 64
            let skyMaterial = SCNMaterial()
            skyMaterial.lightingModel = .constant
            skyMaterial.diffuse.contents = AtmosphereTexture.sky
            skyMaterial.isDoubleSided = true
            skyMaterial.writesToDepthBuffer = false
            skySphere.materials = [skyMaterial]
            skyNode.geometry = skySphere
            skyNode.renderingOrder = -100
            scene.rootNode.addChildNode(skyNode)

            applyCamera()

            let hemisphere = SCNLight()
            hemisphere.type = .ambient
            hemisphere.color = UIColor(white: 0.58, alpha: 1)
            let hemisphereNode = SCNNode()
            hemisphereNode.light = hemisphere
            scene.rootNode.addChildNode(hemisphereNode)

            let sun = SCNLight()
            sun.type = .directional
            sun.color = UIColor(red: 1, green: 0.93, blue: 0.78, alpha: 1)
            sun.intensity = 920
            let sunNode = SCNNode()
            sunNode.light = sun
            sunNode.eulerAngles = SCNVector3(-0.95, -0.55, 0)
            scene.rootNode.addChildNode(sunNode)

            scene.rootNode.addChildNode(contentNode)
        }

        func resetCamera() {
            cameraTarget = SIMD3<Float>(0, 0, 0)
            cameraDistance = 117
            cameraAzimuth = 0
            cameraElevationAngle = atan2(67.0, 96.0)
            applyCamera()
        }

        private func applyCamera() {
            targetNode.position = SCNVector3(cameraTarget.x, cameraTarget.y, cameraTarget.z)
            let horizontalDistance = cos(cameraElevationAngle) * cameraDistance
            cameraNode.position = SCNVector3(
                cameraTarget.x + Float(horizontalDistance * sin(cameraAzimuth)),
                cameraTarget.y + Float(sin(cameraElevationAngle) * cameraDistance),
                cameraTarget.z + Float(horizontalDistance * cos(cameraAzimuth))
            )
            skyNode.position = cameraNode.position
            if abs(cameraAzimuth - lastReportedAzimuth) > 0.015 {
                lastReportedAzimuth = cameraAzimuth
                onCameraAzimuth(cameraAzimuth)
            }
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            if recognizer.state == .ended || recognizer.state == .cancelled {
                requestRecenterIfNeeded()
                return
            }
            guard recognizer.state == .changed, let view = sceneView else { return }
            let translation = recognizer.translation(in: view)
            recognizer.setTranslation(.zero, in: view)

            let worldPerPoint = cameraDistance / max(Double(view.bounds.height), 1) * 1.08
            let dx = Double(translation.x) * worldPerPoint
            let dy = Double(translation.y) * worldPerPoint
            let forwardX = -sin(cameraAzimuth)
            let forwardZ = -cos(cameraAzimuth)
            let rightX = -forwardZ
            let rightZ = forwardX

            cameraTarget.x += Float((-rightX * dx) + (forwardX * dy))
            cameraTarget.z += Float((-rightZ * dx) + (forwardZ * dy))
            let panLimit: Float = 35
            cameraTarget.x = min(panLimit, max(-panLimit, cameraTarget.x))
            cameraTarget.z = min(panLimit, max(-panLimit, cameraTarget.z))
            applyCamera()
            requestPrefetchIfNeeded()
            requestRecenterIfNeeded()
        }


        private func edgeCoordinate(tileFraction: Float, lookaheadTiles: Float = 0) -> CLLocationCoordinate2D? {
            guard recenteringEnabled, let patch = currentPatch else { return nil }
            let tileWorldSize = Float(patch.worldSize) / Float(patch.tileCount)
            let furthestOffset = max(abs(cameraTarget.x), abs(cameraTarget.z))
            guard furthestOffset > tileWorldSize * tileFraction else { return nil }
            var uv = patch.normalizedUV(forSceneX: cameraTarget.x, z: cameraTarget.z)
            let lookaheadUV = Double(lookaheadTiles) / Double(patch.tileCount)
            if abs(cameraTarget.x) >= abs(cameraTarget.z) {
                uv.x += lookaheadUV * (cameraTarget.x >= 0 ? 1 : -1)
            } else {
                uv.y += lookaheadUV * (cameraTarget.z >= 0 ? 1 : -1)
            }
            guard uv.x > 0.02, uv.x < 0.98, uv.y > 0.02, uv.y < 0.98 else { return nil }
            return patch.coordinate(forNormalizedUV: uv)
        }

        private func requestPrefetchIfNeeded() {
            guard let coordinate = edgeCoordinate(tileFraction: 0.3, lookaheadTiles: 0.65) else { return }
            onPrefetch(coordinate)
        }

        private func requestRecenterIfNeeded() {
            guard let coordinate = edgeCoordinate(tileFraction: 0.55) else { return }
            pendingRecenterCoordinate = coordinate
            recenterTriggerTarget = cameraTarget
            onRecenter(coordinate)
        }

        @objc func handleTilt(_ recognizer: UIPanGestureRecognizer) {
            guard recognizer.state == .changed, let view = sceneView else { return }
            let translation = recognizer.translation(in: view)
            recognizer.setTranslation(.zero, in: view)
            cameraElevationAngle += Double(translation.y) * 0.0045
            cameraElevationAngle = min(1.38, max(0.24, cameraElevationAngle))
            applyCamera()
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            guard recognizer.state == .changed || recognizer.state == .ended else { return }
            if recognizer.state == .changed {
                cameraDistance /= Double(recognizer.scale)
                cameraDistance = min(400, max(18, cameraDistance))
                recognizer.scale = 1
                applyCamera()
            }
            requestLevelOfDetailIfNeeded()
        }

        private func desiredZoomLevel(for patch: TerrainPatch) -> Int {
            let viewMeters = cameraDistance / patch.metersToWorldUnits
            switch viewMeters {
            case ..<3_000: return 15
            case ..<11_000: return 14
            case ..<32_000: return 13
            case ..<60_000: return 12
            default: return 11
            }
        }

        private func requestLevelOfDetailIfNeeded() {
            guard recenteringEnabled, let patch = currentPatch else { return }
            let desired = desiredZoomLevel(for: patch)
            guard desired != patch.zoom else { return }
            let now = Date().timeIntervalSince1970
            guard now - lastDetailRequestTime > 2 else { return }
            lastDetailRequestTime = now
            let uv = patch.normalizedUV(forSceneX: cameraTarget.x, z: cameraTarget.z)
            guard uv.x > 0.02, uv.x < 0.98, uv.y > 0.02, uv.y < 0.98 else { return }
            let coordinate = patch.coordinate(forNormalizedUV: uv)
            pendingRecenterCoordinate = coordinate
            recenterTriggerTarget = cameraTarget
            onLevelOfDetail(coordinate, desired)
        }

        @objc func handleRotation(_ recognizer: UIRotationGestureRecognizer) {
            guard recognizer.state == .changed else { return }
            cameraAzimuth -= Double(recognizer.rotation)
            recognizer.rotation = 0
            applyCamera()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        func rebuildContent(
            patch: TerrainPatch?,
            imagery: UIImage?,
            slopeShadingEnabled: Bool,
            trails: [Trail],
            peaks: [Peak],
            importedRoute: ImportedRoute?,
            selectedTrailID: String?,
            userCoordinate: CLLocationCoordinate2D?,
            routeFocusCoordinate: CLLocationCoordinate2D?,
            trackedCoordinates: [CLLocationCoordinate2D],
            routeBuilderCoordinates: [CLLocationCoordinate2D],
            inspection: TerrainInspection?
        ) {
            configureSceneIfNeeded()
            currentPatch = patch

            guard let patch else {
                contentNode.childNodes.forEach { $0.removeFromParentNode() }
                renderedPatchID = nil
                renderedTerrainKey = nil
                renderedTrailsKey = nil
                renderedPeaksKey = nil
                return
            }
            if patch.id != renderedPatchID {
                renderedPatchID = patch.id
                let scaleRatio: Double
                if let previousScale = renderedMetersToWorldUnits, previousScale != patch.metersToWorldUnits {
                    scaleRatio = patch.metersToWorldUnits / previousScale
                } else {
                    scaleRatio = 1
                }
                if let pendingRecenterCoordinate,
                   let pendingUV = patch.normalizedUV(for: pendingRecenterCoordinate) {
                    let drift = (cameraTarget - recenterTriggerTarget) * Float(scaleRatio)
                    cameraTarget = SIMD3<Float>(
                        Float((pendingUV.x - 0.5) * patch.worldSize),
                        0,
                        Float((pendingUV.y - 0.5) * patch.worldSize)
                    ) + drift
                } else {
                    cameraTarget = SIMD3<Float>(0, 0, 0)
                }
                self.pendingRecenterCoordinate = nil
                if scaleRatio != 1 {
                    cameraDistance *= scaleRatio
                    cameraDistance = min(400, max(18, cameraDistance))
                }
                renderedMetersToWorldUnits = patch.metersToWorldUnits
                applyCamera()
            }

            let patchKey = "\(patch.zoom)/\(patch.tileX0)/\(patch.tileY0)/\(patch.tileCount)/\(patch.gridSize)"
            updateTerrainNode(patch: patch, imagery: imagery, slopeShadingEnabled: slopeShadingEnabled, patchKey: patchKey)
            updateTrailsNode(patch: patch, trails: trails, selectedTrailID: selectedTrailID, patchKey: patchKey)
            updatePeaksNode(patch: patch, peaks: peaks, patchKey: patchKey)
            updateOverlayNodes(patch: patch, importedRoute: importedRoute, inspection: inspection)
            rebuildPositionNodes(patch: patch, userCoordinate: userCoordinate, routeFocusCoordinate: routeFocusCoordinate, trackedCoordinates: trackedCoordinates, routeBuilderCoordinates: routeBuilderCoordinates)
        }

        private func updateTerrainNode(patch: TerrainPatch, imagery: UIImage?, slopeShadingEnabled: Bool, patchKey: String) {
            let key = "\(patchKey)|\(imagery == nil ? "flat" : "img")|\(slopeShadingEnabled ? "slope" : "standard")"
            guard key != renderedTerrainKey else { return }
            if let cached = Coordinator.terrainNodeCache.object(forKey: key as NSString) {
                installNode(cached, named: "terrain", atFront: true)
                renderedTerrainKey = key
                return
            }
            terrainBuildGeneration += 1
            let generation = terrainBuildGeneration
            renderedTerrainKey = key
            Task.detached(priority: .userInitiated) { [weak self] in
                let node = TerrainMeshBuilder.makeTerrainNode(patch: patch, imagery: imagery, style: slopeShadingEnabled ? .slope : .standard)
                Coordinator.terrainNodeCache.setObject(node, forKey: key as NSString)
                DispatchQueue.main.async {
                    guard let self, generation == self.terrainBuildGeneration, self.renderedTerrainKey == key else { return }
                    self.installNode(node, named: "terrain", atFront: true)
                }
            }
        }

        private func updateTrailsNode(patch: TerrainPatch, trails: [Trail], selectedTrailID: String?, patchKey: String) {
            let key = "\(patchKey)|\(trails.count)|\(trails.first?.id ?? "-")|\(trails.last?.id ?? "-")|\(selectedTrailID ?? "-")"
            guard key != renderedTrailsKey else { return }
            if let cached = Coordinator.trailsNodeCache.object(forKey: key as NSString) {
                installNode(cached, named: "trails", atFront: false)
                renderedTrailsKey = key
                return
            }
            trailsBuildGeneration += 1
            let generation = trailsBuildGeneration
            renderedTrailsKey = key
            Task.detached(priority: .userInitiated) { [weak self] in
                let node = TerrainMeshBuilder.makeTrailsNode(patch: patch, trails: trails, selectedTrailID: selectedTrailID)
                Coordinator.trailsNodeCache.setObject(node, forKey: key as NSString)
                DispatchQueue.main.async {
                    guard let self, generation == self.trailsBuildGeneration, self.renderedTrailsKey == key else { return }
                    self.installNode(node, named: "trails", atFront: false)
                }
            }
        }

        private func updatePeaksNode(patch: TerrainPatch, peaks: [Peak], patchKey: String) {
            let key = "\(patchKey)|\(peaks.count)|\(peaks.first?.id ?? "-")"
            guard key != renderedPeaksKey else { return }
            if let cached = Coordinator.peaksNodeCache.object(forKey: key as NSString) {
                installNode(cached, named: "peaks", atFront: false)
                renderedPeaksKey = key
                return
            }
            peaksBuildGeneration += 1
            let generation = peaksBuildGeneration
            renderedPeaksKey = key
            Task.detached(priority: .userInitiated) { [weak self] in
                let node = TerrainMeshBuilder.makePeaksNode(patch: patch, peaks: peaks)
                Coordinator.peaksNodeCache.setObject(node, forKey: key as NSString)
                DispatchQueue.main.async {
                    guard let self, generation == self.peaksBuildGeneration, self.renderedPeaksKey == key else { return }
                    self.installNode(node, named: "peaks", atFront: false)
                }
            }
        }

        private func installNode(_ node: SCNNode, named name: String, atFront: Bool) {
            contentNode.childNodes.filter { $0.name == name }.forEach { $0.removeFromParentNode() }
            if atFront {
                contentNode.insertChildNode(node, at: 0)
            } else {
                contentNode.addChildNode(node)
            }
        }

        private func updateOverlayNodes(patch: TerrainPatch, importedRoute: ImportedRoute?, inspection: TerrainInspection?) {
            contentNode.childNodes.filter { $0.name == "imported-route" || $0.name == "inspection-marker" }.forEach { $0.removeFromParentNode() }
            if let importedRoute {
                contentNode.addChildNode(TerrainMeshBuilder.makeImportedRouteNode(patch: patch, route: importedRoute))
            }
            if let inspection, let position = patch.scenePosition(for: inspection.coordinate) {
                let marker = TerrainMeshBuilder.makeMarker(color: UIColor.systemOrange, radius: 0.58)
                marker.name = "inspection-marker"
                marker.position = SCNVector3(position.x, position.y + 0.5, position.z)
                contentNode.addChildNode(marker)
            }
        }

        @objc func handleTap(_ recognizer: UITapGestureRecognizer) {
            guard recognizer.state == .ended,
                  let view = sceneView,
                  let terrainNode = contentNode.childNodes.first(where: { $0.name == "terrain" }) else {
                return
            }

            let location = recognizer.location(in: view)
            let results = view.hitTest(location, options: [
                .searchMode: SCNHitTestSearchMode.closest.rawValue,
                .ignoreHiddenNodes: true
            ])

            guard let result = results.first(where: { $0.node == terrainNode || $0.node.parent == terrainNode }) else {
                return
            }

            guard let patch = currentPatch else { return }
            let local = result.localCoordinates
            let uv = patch.normalizedUV(forSceneX: Float(local.x), z: Float(local.z))
            guard uv.x >= 0, uv.x <= 1, uv.y >= 0, uv.y <= 1 else { return }
            let coordinate = patch.coordinate(forNormalizedUV: uv)
            let inspection = TerrainInspection(
                coordinate: coordinate,
                elevationMeters: patch.elevation(atNormalizedUV: uv),
                slopeDegrees: patch.slopeDegrees(atNormalizedUV: uv)
            )
            onInspect(inspection)
        }

        func rebuildPositionNodes(
            patch: TerrainPatch?,
            userCoordinate: CLLocationCoordinate2D?,
            routeFocusCoordinate: CLLocationCoordinate2D?,
            trackedCoordinates: [CLLocationCoordinate2D],
            routeBuilderCoordinates: [CLLocationCoordinate2D]
        ) {
            contentNode.childNodes.filter { $0.name == "positions" }.forEach { $0.removeFromParentNode() }
            guard let patch else { return }

            let container = SCNNode()
            container.name = "positions"
            if !trackedCoordinates.isEmpty {
                container.addChildNode(TerrainMeshBuilder.makeTrackedRouteNode(patch: patch, coordinates: trackedCoordinates))
            }
            if routeBuilderCoordinates.count > 1,
               let previewNode = TerrainMeshBuilder.makeRouteRibbon(coordinates: routeBuilderCoordinates, patch: patch, color: UIColor.systemOrange) {
                container.addChildNode(previewNode)
            }

            for (index, coordinate) in routeBuilderCoordinates.enumerated() {
                guard let position = patch.scenePosition(for: coordinate) else { continue }
                let markerNode = SCNNode(geometry: SCNSphere(radius: 0.85))
                markerNode.geometry?.firstMaterial?.diffuse.contents = index == 0 ? UIColor.systemGreen : UIColor.systemOrange
                markerNode.position = SCNVector3(position.x, position.y + 0.75, position.z)
                container.addChildNode(markerNode)
            }

            if let routeFocusCoordinate, let position = patch.scenePosition(for: routeFocusCoordinate) {
                let marker = TerrainMeshBuilder.makeMarker(color: UIColor.systemBlue, radius: 0.62)
                marker.position = SCNVector3(position.x, position.y + 0.58, position.z)
                container.addChildNode(marker)
            }
            if let userCoordinate, let position = patch.scenePosition(for: userCoordinate) {
                let marker = TerrainMeshBuilder.makeMarker(color: UIColor.systemBlue, radius: 0.7)
                marker.position = SCNVector3(position.x, position.y + 0.65, position.z)
                container.addChildNode(marker)
            }
            contentNode.addChildNode(container)
        }

        private var currentPatch: TerrainPatch?
        private var renderedPatchID: UUID?
        private var renderedTerrainKey: String?
        private var renderedTrailsKey: String?
        private var renderedPeaksKey: String?
        private var terrainBuildGeneration = 0
        private var trailsBuildGeneration = 0
        private var peaksBuildGeneration = 0

        private static let terrainNodeCache: NSCache<NSString, SCNNode> = {
            let cache = NSCache<NSString, SCNNode>()
            cache.countLimit = 4
            return cache
        }()

        private static let trailsNodeCache: NSCache<NSString, SCNNode> = {
            let cache = NSCache<NSString, SCNNode>()
            cache.countLimit = 8
            return cache
        }()

        private static let peaksNodeCache: NSCache<NSString, SCNNode> = {
            let cache = NSCache<NSString, SCNNode>()
            cache.countLimit = 8
            return cache
        }()

    }
}

private enum AtmosphereTexture {
    static let sky: UIImage = {
        let size = CGSize(width: 1024, height: 1024)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            let colors = [
                UIColor(red: 0.16, green: 0.43, blue: 0.84, alpha: 1).cgColor,
                UIColor(red: 0.43, green: 0.69, blue: 0.94, alpha: 1).cgColor,
                UIColor(red: 0.80, green: 0.89, blue: 0.96, alpha: 1).cgColor,
                UIColor(red: 0.90, green: 0.95, blue: 0.98, alpha: 1).cgColor
            ] as CFArray
            let locations: [CGFloat] = [0, 0.42, 0.76, 1]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locations) {
                context.cgContext.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: size.width / 2, y: 0),
                    end: CGPoint(x: size.width / 2, y: size.height),
                    options: []
                )
            }

            let sunCenter = CGPoint(x: size.width * 0.72, y: size.height * 0.18)
            let glowColors = [
                UIColor(red: 1, green: 0.96, blue: 0.76, alpha: 0.55).cgColor,
                UIColor(red: 1, green: 0.96, blue: 0.76, alpha: 0).cgColor
            ] as CFArray
            if let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0, 1]) {
                context.cgContext.drawRadialGradient(
                    glow,
                    startCenter: sunCenter,
                    startRadius: 0,
                    endCenter: sunCenter,
                    endRadius: size.width * 0.33,
                    options: []
                )
            }
        }
    }()
}
