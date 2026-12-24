import SwiftUI
import SceneKit
import CoreLocation
import simd

struct TerrainSceneView: UIViewRepresentable {
    let patch: TerrainPatch?
    let imagery: UIImage?
    let trails: [Trail]
    let importedRoute: ImportedRoute?
    let selectedTrailID: String?
    let userCoordinate: CLLocationCoordinate2D?
    let routeFocusCoordinate: CLLocationCoordinate2D?
    let trackedCoordinates: [CLLocationCoordinate2D]
    let routeBuilderCoordinates: [CLLocationCoordinate2D]
    let inspection: TerrainInspection?
    let sceneRevision: Int
    let positionRevision: Int
    let cameraResetRevision: Int
    let onInspect: (TerrainInspection) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onInspect: onInspect)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = context.coordinator.scene
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.backgroundColor = UIColor(red: 0.48, green: 0.69, blue: 0.90, alpha: 1)
        view.antialiasingMode = .multisampling4X
        view.preferredFramesPerSecond = 60
        view.isPlaying = true

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.sceneView = view
        context.coordinator.configureSceneIfNeeded()
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        if cameraResetRevision != context.coordinator.lastCameraResetRevision {
            context.coordinator.lastCameraResetRevision = cameraResetRevision
            context.coordinator.resetCamera()
        }
        if sceneRevision != context.coordinator.lastRevision {
            context.coordinator.lastRevision = sceneRevision
            context.coordinator.rebuildContent(
                patch: patch,
                imagery: imagery,
                trails: trails,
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

    final class Coordinator: NSObject {
        let scene = SCNScene()
        weak var sceneView: SCNView?
        var lastRevision = -1
        var lastPositionRevision = -1
        var lastCameraResetRevision = -1
        var onInspect: (TerrainInspection) -> Void

        private let contentNode = SCNNode()
        private let cameraNode = SCNNode()
        private let targetNode = SCNNode()
        private var configured = false

        init(onInspect: @escaping (TerrainInspection) -> Void) {
            self.onInspect = onInspect
        }

        func configureSceneIfNeeded() {
            guard !configured else { return }
            configured = true

            scene.background.contents = AtmosphereTexture.sky
            scene.fogStartDistance = 96
            scene.fogEndDistance = 220
            scene.fogColor = UIColor(red: 0.76, green: 0.86, blue: 0.94, alpha: 1)

            targetNode.position = SCNVector3(0, 0, 0)
            scene.rootNode.addChildNode(targetNode)

            let camera = SCNCamera()
            camera.fieldOfView = 54
            camera.zNear = 0.1
            camera.zFar = 500
            cameraNode.camera = camera
            cameraNode.position = SCNVector3(0, 67, 96)
            let lookAt = SCNLookAtConstraint(target: targetNode)
            lookAt.isGimbalLockEnabled = true
            cameraNode.constraints = [lookAt]
            scene.rootNode.addChildNode(cameraNode)
            sceneView?.pointOfView = cameraNode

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
            targetNode.position = SCNVector3(0, 0, 0)
            cameraNode.position = SCNVector3(0, 67, 96)
        }

        func rebuildContent(
            patch: TerrainPatch?,
            imagery: UIImage?,
            trails: [Trail],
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
            contentNode.childNodes.forEach { $0.removeFromParentNode() }

            guard let patch else {
                return
            }

            let terrainNode = TerrainMeshBuilder.makeTerrainNode(patch: patch, imagery: imagery)
            contentNode.addChildNode(terrainNode)

            let trailsNode = TerrainMeshBuilder.makeTrailsNode(patch: patch, trails: trails, selectedTrailID: selectedTrailID)
            contentNode.addChildNode(trailsNode)

            if let importedRoute {
                contentNode.addChildNode(TerrainMeshBuilder.makeImportedRouteNode(patch: patch, route: importedRoute))
            }

            rebuildPositionNodes(patch: patch, userCoordinate: userCoordinate, routeFocusCoordinate: routeFocusCoordinate, trackedCoordinates: trackedCoordinates, routeBuilderCoordinates: routeBuilderCoordinates)

            if let inspection, let position = patch.scenePosition(for: inspection.coordinate) {
                let marker = TerrainMeshBuilder.makeMarker(color: UIColor.systemOrange, radius: 0.58)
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
                UIColor(red: 0.80, green: 0.90, blue: 0.98, alpha: 1).cgColor,
                UIColor(red: 0.93, green: 0.96, blue: 0.98, alpha: 1).cgColor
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
