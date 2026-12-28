import Foundation
import CoreLocation
import Combine
import UIKit

struct AreaPreset: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: AreaPreset, rhs: AreaPreset) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

@MainActor
final class TerrainExplorerViewModel: ObservableObject {
    @Published private(set) var patch: TerrainPatch?
    @Published private(set) var imagery: UIImage?
    @Published private(set) var trails: [Trail] = []
    @Published private(set) var peaks: [Peak] = []
    @Published var selectedTrailID: String? {
        didSet { sceneRevision += 1 }
    }
    @Published private(set) var isLoading = false
    @Published private(set) var isSearching = false
    @Published var statusMessage = "Loading terrain…"
    @Published var searchText = ""
    @Published var searchResults: [PlaceSearchResult] = []
    @Published private(set) var placeName = "Yosemite Valley"
    @Published private(set) var inspection: TerrainInspection?
    @Published private(set) var importedRoute: ImportedRoute?
    @Published private(set) var routeProfile: RouteProfile?
    @Published var analysisMode: ElevationAnalysisMode = .meaningful {
        didSet { reanalyzeRoute() }
    }
    @Published private(set) var profileFocusDistanceMeters: Double = 0
    @Published private(set) var routeFocusCoordinate: CLLocationCoordinate2D?
    @Published private(set) var currentRouteExportURL: URL?
    @Published var usesImagery = true
    @Published var cameraAzimuth: Double = 0
    @Published var slopeShadingEnabled = false {
        didSet { sceneRevision += 1 }
    }
    @Published var linksRecordingToImportedRoute = true
    @Published var isRouteBuilderActive = false
    @Published private(set) var routeWaypoints: [RouteWaypoint] = []
    @Published private(set) var savedRoutes: [ImportedRoute] = []
    @Published var routeBuilderMakesLoop = false
    @Published private(set) var sceneRevision = 0
    @Published private(set) var positionRevision = 0
    @Published private(set) var cameraResetRevision = 0
    @Published private(set) var sheetRevealRequest = 0
    @Published private(set) var offlineDownloadProgress: Double?
    @Published private(set) var isDownloadingOfflineArea = false
    @Published private(set) var hasOfflineData = false

    let locationService = LocationService()
    let presets = [
        AreaPreset(name: "Yosemite", coordinate: CLLocationCoordinate2D(latitude: 37.7456, longitude: -119.5936)),
        AreaPreset(name: "Rainier", coordinate: CLLocationCoordinate2D(latitude: 46.8523, longitude: -121.7603)),
        AreaPreset(name: "Zion", coordinate: CLLocationCoordinate2D(latitude: 37.2982, longitude: -113.0263)),
        AreaPreset(name: "Tetons", coordinate: CLLocationCoordinate2D(latitude: 43.7904, longitude: -110.6817)),
        AreaPreset(name: "Banff", coordinate: CLLocationCoordinate2D(latitude: 51.1784, longitude: -115.5708))
    ]

    private let searchService = SearchService()
    private let routeStore = RouteLibraryStore.shared
    private var cancellables = Set<AnyCancellable>()
    private var loadGeneration = 0
    private var searchGeneration = 0
    private var prefetchedTerrainKeys = Set<String>()
    private var terrainRecenterInFlight = false
    private var queuedRecenter: (coordinate: CLLocationCoordinate2D, zoom: Int?)?

    init() {
        savedRoutes = routeStore.loadRoutes()
        hasOfflineData = DiskDataCache.hasPins(namespace: "elevation-tiles") || DiskDataCache.hasPins(namespace: "imagery-tiles")
        locationService.objectWillChange
            .sink { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.positionRevision += 1
                }
            }
            .store(in: &cancellables)
    }

    var centerCoordinate: CLLocationCoordinate2D {
        patch?.center ?? presets[0].coordinate
    }

    var trackedCoordinates: [CLLocationCoordinate2D] {
        locationService.recordedCoordinates
    }

    func loadInitial() async {
        guard patch == nil else { return }
        let defaults = UserDefaults.standard
        if let latitude = defaults.object(forKey: "lastLatitude") as? Double,
           let longitude = defaults.object(forKey: "lastLongitude") as? Double,
           let name = defaults.string(forKey: "lastPlaceName") {
            let zoom = defaults.object(forKey: "lastZoom") as? Int ?? 13
            await load(center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), name: name, zoom: zoom)
        } else {
            await load(center: presets[0].coordinate, name: presets[0].name)
        }
    }

    private func rememberLocation(center: CLLocationCoordinate2D, name: String, zoom: Int) {
        let defaults = UserDefaults.standard
        defaults.set(center.latitude, forKey: "lastLatitude")
        defaults.set(center.longitude, forKey: "lastLongitude")
        defaults.set(name, forKey: "lastPlaceName")
        defaults.set(zoom, forKey: "lastZoom")
    }

    @discardableResult
    func load(center: CLLocationCoordinate2D, name: String, zoom: Int = 13, radius: Int = 2, gridSize: Int = 225, preserveImportedRoute: Bool = false, quiet: Bool = false) async -> Bool {
        if !quiet {
            queuedRecenter = nil
        }
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        if !quiet {
            statusMessage = "Loading terrain for \(name)…"
        }
        placeName = name
        inspection = nil
        selectedTrailID = nil
        if !preserveImportedRoute {
            importedRoute = nil
            routeProfile = nil
            routeFocusCoordinate = nil
            currentRouteExportURL = nil
            profileFocusDistanceMeters = 0
        }

        do {
            let loadedPatch = try await TerrainTileLoader.shared.loadPatch(center: center, zoom: zoom, radius: radius, gridSize: gridSize)
            guard generation == loadGeneration else { return false }

            async let trailResult = OverpassService.shared.trails(
                south: loadedPatch.south,
                west: loadedPatch.west,
                north: loadedPatch.north,
                east: loadedPatch.east
            )
            async let imageryResult = TerrainImageryLoader.shared.texture(
                tileX0: loadedPatch.tileX0,
                tileY0: loadedPatch.tileY0,
                tileCount: loadedPatch.tileCount,
                zoom: loadedPatch.zoom
            )

            // Wait for imagery before swapping the patch so streaming recenters
            // don't flash untextured terrain; trails arrive when ready.
            var loadedImagery: UIImage?
            if usesImagery {
                loadedImagery = try? await imageryResult
            }
            guard generation == loadGeneration else { return false }

            patch = loadedPatch
            reanalyzeRoute()
            trails = []
            peaks = []
            imagery = loadedImagery
            sceneRevision += 1
            if !quiet {
                statusMessage = "Loading trails…"
            }

            if usesImagery, loadedImagery == nil {
                retryImageryLoad(for: loadedPatch)
            }

            if let overpassResult = try? await trailResult, generation == loadGeneration {
                trails = overpassResult.trails
                peaks = overpassResult.peaks
                sceneRevision += 1
            }

            guard generation == loadGeneration else { return false }
            statusMessage = trails.isEmpty ? "Terrain ready — no mapped trails found here" : "Terrain ready — \(trails.count) trails loaded"
            rememberLocation(center: center, name: name, zoom: zoom)
        } catch {
            guard generation == loadGeneration else { return false }
            statusMessage = error.localizedDescription
            isLoading = false
            return false
        }

        isLoading = false
        return true
    }

    func importRoute(from url: URL) async {
        do {
            let accessing = url.startAccessingSecurityScopedResource()
            defer {
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
            }
            let data = try Data(contentsOf: url)
            let route = try RouteFileParser.parse(data: data, filename: url.lastPathComponent)
            statusMessage = "Centering terrain on \(route.name)…"
            let configuration = terrainConfiguration(forRouteSpan: route.horizontalSpanMeters)
            let loaded = await load(
                center: route.center,
                name: route.name,
                zoom: configuration.zoom,
                radius: configuration.radius,
                preserveImportedRoute: true
            )
            guard loaded else { return }
            activateRoute(route, status: "Imported \(route.name)")
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func loadSampleRoute() async {
        guard let url = Bundle.main.url(forResource: "sample-mist-trail", withExtension: "gpx") else {
            statusMessage = "The bundled sample route is missing"
            return
        }
        await importRoute(from: url)
    }

    func clearImportedRoute() {
        importedRoute = nil
        routeProfile = nil
        routeFocusCoordinate = nil
        currentRouteExportURL = nil
        profileFocusDistanceMeters = 0
        sceneRevision += 1
        if patch != nil {
            statusMessage = trails.isEmpty ? "Terrain ready — no mapped trails found here" : "Terrain ready — \(trails.count) trails loaded"
        }
    }

    func saveCurrentRoute() {
        guard let importedRoute else {
            statusMessage = "There is no active route to save"
            return
        }
        routeStore.save(importedRoute)
        savedRoutes = routeStore.loadRoutes()
        statusMessage = "Saved \(importedRoute.name)"
    }

    func openSavedRoute(_ route: ImportedRoute) async {
        statusMessage = "Centering terrain on \(route.name)…"
        let configuration = terrainConfiguration(forRouteSpan: route.horizontalSpanMeters)
        let loaded = await load(
            center: route.center,
            name: route.name,
            zoom: configuration.zoom,
            radius: configuration.radius,
            gridSize: configuration.gridSize,
            preserveImportedRoute: true
        )
        guard loaded else { return }
        activateRoute(route, status: "Opened \(route.name)")
    }

    func deleteSavedRoute(_ route: ImportedRoute) {
        routeStore.delete(id: route.id)
        savedRoutes = routeStore.loadRoutes()
        if importedRoute?.id == route.id {
            clearImportedRoute()
        }
        statusMessage = "Deleted \(route.name)"
    }

    func scrubRouteProfile(to distanceMeters: Double) {
        guard let profile = routeProfile else { return }
        let clampedDistance = max(0, min(profile.totalDistanceMeters, distanceMeters))
        profileFocusDistanceMeters = clampedDistance
        routeFocusCoordinate = profile.point(atDistance: clampedDistance)?.coordinate
        positionRevision += 1
    }

    func routeRecordingStatus() -> (distanceAlongMeters: Double, offRouteMeters: Double)? {
        guard linksRecordingToImportedRoute,
              let coordinate = locationService.currentCoordinate,
              let profile = routeProfile,
              !profile.points.isEmpty else {
            return nil
        }

        var nearest = profile.points[0]
        var nearestDistance = Double.greatestFiniteMagnitude
        for point in profile.points {
            let distance = GeoMath.distanceMeters(from: coordinate, to: point.coordinate)
            if distance < nearestDistance {
                nearestDistance = distance
                nearest = point
            }
        }
        guard nearestDistance < 150 else { return nil }
        return (nearest.distanceMeters, nearestDistance)
    }

    private func activateRoute(_ route: ImportedRoute, status: String) {
        importedRoute = route
        reanalyzeRoute()
        if let first = routeProfile?.points.first {
            profileFocusDistanceMeters = first.distanceMeters
            routeFocusCoordinate = first.coordinate
        }
        sceneRevision += 1
        positionRevision += 1
        currentRouteExportURL = try? GPXExporter.writeFile(for: route)
        sheetRevealRequest += 1
        statusMessage = status
    }

    private func reanalyzeRoute() {
        guard let importedRoute, let patch else {
            routeProfile = nil
            return
        }
        routeProfile = RouteAnalyzer.analyze(route: importedRoute, patch: patch, mode: analysisMode)
    }

    private func terrainConfiguration(forRouteSpan spanMeters: Double) -> (zoom: Int, radius: Int, gridSize: Int) {
        switch spanMeters {
        case ..<5_000:
            return (14, 1, 177)
        case ..<10_000:
            return (13, 1, 177)
        case ..<22_000:
            return (13, 2, 177)
        case ..<42_000:
            return (12, 2, 161)
        case ..<75_000:
            return (11, 2, 145)
        default:
            return (10, 2, 129)
        }
    }

    func performSearch() async {
        searchGeneration += 1
        let generation = searchGeneration
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count > 1 else {
            searchResults = []
            isSearching = false
            return
        }

        isSearching = true
        do {
            let results = try await searchService.search(query: query, near: centerCoordinate)
            guard generation == searchGeneration else { return }
            searchResults = results
        } catch {
            guard generation == searchGeneration else { return }
            searchResults = []
        }
        isSearching = false
    }

    func select(_ result: PlaceSearchResult) {
        searchResults = []
        searchText = ""
        Task {
            await load(center: result.coordinate, name: result.title)
        }
    }


    func prefetchTerrain(at coordinate: CLLocationCoordinate2D) {
        guard let patch, !isLoading else { return }
        let radius = (patch.tileCount - 1) / 2
        let tileX = GeoMath.tileX(longitude: coordinate.longitude, zoom: patch.zoom)
        let tileY = GeoMath.tileY(latitude: coordinate.latitude, zoom: patch.zoom)
        let key = "\(patch.zoom)/\(tileX)/\(tileY)/\(radius)"
        guard !prefetchedTerrainKeys.contains(key) else { return }
        prefetchedTerrainKeys.insert(key)
        if prefetchedTerrainKeys.count > 24, let first = prefetchedTerrainKeys.first {
            prefetchedTerrainKeys.remove(first)
        }

        let gridSize = patch.gridSize
        Task {
            guard let prefetchedPatch = try? await TerrainTileLoader.shared.loadPatch(
                center: coordinate,
                zoom: patch.zoom,
                radius: radius,
                gridSize: gridSize
            ) else {
                prefetchedTerrainKeys.remove(key)
                return
            }
            _ = try? await TerrainImageryLoader.shared.texture(
                tileX0: prefetchedPatch.tileX0,
                tileY0: prefetchedPatch.tileY0,
                tileCount: prefetchedPatch.tileCount,
                zoom: prefetchedPatch.zoom
            )
            _ = try? await OverpassService.shared.trails(
                south: prefetchedPatch.south,
                west: prefetchedPatch.west,
                north: prefetchedPatch.north,
                east: prefetchedPatch.east
            )
        }
    }

    func recenterTerrain(at coordinate: CLLocationCoordinate2D) {
        guard let patch else { return }
        guard !terrainRecenterInFlight else {
            queuedRecenter = (coordinate, nil)
            return
        }
        terrainRecenterInFlight = true
        Task {
            await load(
                center: coordinate,
                name: "Explored terrain",
                zoom: patch.zoom,
                radius: (patch.tileCount - 1) / 2,
                gridSize: patch.gridSize,
                preserveImportedRoute: true,
                quiet: true
            )
            terrainRecenterInFlight = false
            drainQueuedRecenter()
        }
    }

    func recenterTerrainWithZoom(at coordinate: CLLocationCoordinate2D, zoom: Int) {
        guard let patch else { return }
        guard !terrainRecenterInFlight else {
            queuedRecenter = (coordinate, zoom)
            return
        }
        guard zoom != patch.zoom else { return }
        terrainRecenterInFlight = true
        let radius = (patch.tileCount - 1) / 2
        let gridSize = patch.gridSize
        Task {
            await load(
                center: coordinate,
                name: "Explored terrain",
                zoom: zoom,
                radius: radius,
                gridSize: gridSize,
                preserveImportedRoute: true,
                quiet: true
            )
            terrainRecenterInFlight = false
            drainQueuedRecenter()
        }
    }

    private func drainQueuedRecenter() {
        guard let queued = queuedRecenter else { return }
        queuedRecenter = nil
        if let zoom = queued.zoom {
            recenterTerrainWithZoom(at: queued.coordinate, zoom: zoom)
        } else {
            recenterTerrain(at: queued.coordinate)
        }
    }

    func selectPreset(_ preset: AreaPreset) {
        Task {
            await load(center: preset.coordinate, name: preset.name)
        }
    }

    func inspect(_ inspection: TerrainInspection) {
        self.inspection = inspection
        sceneRevision += 1
    }

    func clearInspection() {
        guard inspection != nil else { return }
        inspection = nil
        sceneRevision += 1
    }

    func handleTerrainTap(_ inspection: TerrainInspection) {
        if isRouteBuilderActive {
            routeWaypoints.append(RouteWaypoint(coordinate: inspection.coordinate))
            statusMessage = "Added waypoint \(routeWaypoints.count)"
            positionRevision += 1
        } else if let trail = nearestTrail(to: inspection.coordinate, maximumDistanceMeters: 45) {
            selectedTrailID = trail.id
            analyzeTrail(trail)
        } else {
            inspect(inspection)
        }
    }

    private func nearestTrail(to coordinate: CLLocationCoordinate2D, maximumDistanceMeters: Double) -> Trail? {
        var best: (trail: Trail, distance: Double)?
        for trail in trails {
            guard trail.points.count > 1 else { continue }
            for index in 1..<trail.points.count {
                let distance = GeoMath.distanceMeters(
                    from: coordinate,
                    toSegmentStart: trail.points[index - 1].coordinate,
                    end: trail.points[index].coordinate
                )
                if distance < (best?.distance ?? maximumDistanceMeters) {
                    best = (trail, distance)
                }
            }
        }
        return best?.trail
    }

    func toggleRouteBuilder() {
        isRouteBuilderActive.toggle()
        statusMessage = isRouteBuilderActive ? "Tap terrain to add route waypoints" : "Route builder closed"
    }

    func removeWaypoint(_ waypoint: RouteWaypoint) {
        routeWaypoints.removeAll { $0.id == waypoint.id }
        positionRevision += 1
    }

    func moveWaypoint(_ waypoint: RouteWaypoint, offset: Int) {
        guard let index = routeWaypoints.firstIndex(where: { $0.id == waypoint.id }) else { return }
        let destination = max(0, min(routeWaypoints.count - 1, index + offset))
        guard destination != index else { return }
        let item = routeWaypoints.remove(at: index)
        routeWaypoints.insert(item, at: destination)
        positionRevision += 1
    }

    func clearWaypoints() {
        routeWaypoints.removeAll()
        positionRevision += 1
    }

    func buildRouteFromWaypoints() {
        guard routeWaypoints.count >= 2 else {
            statusMessage = "Add at least two waypoints to build a route"
            return
        }

        var targets = routeWaypoints
        if routeBuilderMakesLoop, let first = targets.first, targets.last?.id != first.id {
            targets.append(first)
        }

        let graph = TrailGraph(trails: trails)
        var routedPoints: [RoutePoint] = []
        var straightLegs = 0

        func elevation(for coordinate: CLLocationCoordinate2D) -> Double? {
            guard let patch, let uv = patch.normalizedUV(for: coordinate) else { return nil }
            return Double(patch.elevation(atNormalizedUV: uv))
        }

        func appendCoordinate(_ coordinate: CLLocationCoordinate2D) {
            if let last = routedPoints.last,
               GeoMath.distanceMeters(from: last.coordinate, to: coordinate) < 1 {
                return
            }
            routedPoints.append(RoutePoint(coordinate: coordinate, elevationMeters: elevation(for: coordinate), timestamp: nil))
        }

        for index in 1..<targets.count {
            let start = targets[index - 1].coordinate
            let end = targets[index].coordinate
            if let coordinates = graph.route(from: start, to: end) {
                coordinates.forEach(appendCoordinate)
            } else {
                straightLegs += 1
                appendCoordinate(start)
                appendCoordinate(end)
            }
        }

        guard routedPoints.count > 1 else {
            statusMessage = "Could not build a route from those waypoints"
            return
        }

        let route = ImportedRoute(name: routeBuilderMakesLoop ? "Custom loop" : "Custom route", sourceFilename: "Built in Peak Scout", segments: [routedPoints])
        importedRoute = route
        reanalyzeRoute()
        if let first = routeProfile?.points.first {
            profileFocusDistanceMeters = first.distanceMeters
            routeFocusCoordinate = first.coordinate
        }
        sceneRevision += 1
        positionRevision += 1
        if straightLegs > 0 {
            statusMessage = "Built route with \(straightLegs) straight-leg fallback \(straightLegs == 1 ? "section" : "sections")"
        } else {
            statusMessage = graph.isEmpty ? "Built straight-line route — no trail graph loaded" : "Built route along mapped trails"
        }
    }

    func selectTrail(_ trail: Trail) {
        guard selectedTrailID != trail.id else { return }
        selectedTrailID = trail.id
        analyzeTrail(trail)
    }

    func analyzeTrail(_ trail: Trail) {
        guard let patch else { return }
        var segments: [[RoutePoint]] = []
        var current: [RoutePoint] = []

        func finishCurrent() {
            if current.count > 1 {
                segments.append(current)
            }
            current.removeAll(keepingCapacity: true)
        }

        for point in trail.points {
            let coordinate = point.coordinate
            if patch.contains(coordinate) {
                current.append(RoutePoint(coordinate: coordinate, elevationMeters: nil, timestamp: nil))
            } else {
                finishCurrent()
            }
        }
        finishCurrent()

        guard !segments.isEmpty else {
            statusMessage = "\(trail.name) is mostly outside this terrain patch"
            return
        }

        activateRoute(
            ImportedRoute(name: trail.name, sourceFilename: "OpenStreetMap", segments: segments),
            status: "Analyzing \(trail.name)"
        )
        if let profile = routeProfile {
            let miles = profile.totalDistanceMeters / 1_609.344
            let gainFeet = profile.ascentMeters * 3.28084
            statusMessage = String(format: "%@ — %.1f mi · %.0f ft gain", trail.name, miles, gainFeet)
        }
    }

    func downloadCurrentArea() {
        guard let patch, !isDownloadingOfflineArea else { return }
        isDownloadingOfflineArea = true
        offlineDownloadProgress = 0
        statusMessage = "Downloading this area for offline use…"

        let tileX0 = patch.tileX0
        let tileY0 = patch.tileY0
        let tileCount = patch.tileCount
        let zoom = patch.zoom

        Task {
            var jobs: [(zoom: Int, x: Int, y: Int)] = []
            for dx in 0..<tileCount {
                for dy in 0..<tileCount {
                    jobs.append((zoom, tileX0 + dx, tileY0 + dy))
                }
            }
            if zoom < 15 {
                let subCount = tileCount * 2
                for dx in 0..<subCount {
                    for dy in 0..<subCount {
                        jobs.append((zoom + 1, tileX0 * 2 + dx, tileY0 * 2 + dy))
                    }
                }
            }

            let total = jobs.count * 2
            var completed = 0
            for chunkStart in stride(from: 0, to: jobs.count, by: 6) {
                let chunk = Array(jobs[chunkStart..<min(chunkStart + 6, jobs.count)])
                await withTaskGroup(of: Void.self) { group in
                    for job in chunk {
                        group.addTask {
                            try? await TerrainTileLoader.shared.warmTile(zoom: job.zoom, x: job.x, y: job.y)
                        }
                        group.addTask {
                            try? await TerrainImageryLoader.shared.warmTile(zoom: job.zoom, x: job.x, y: job.y)
                        }
                    }
                }
                completed += chunk.count * 2
                offlineDownloadProgress = min(1, Double(completed) / Double(total))
            }

            let keys = jobs.map { "\($0.zoom)/\($0.x)/\($0.y)" }
            DiskDataCache.pin(keys: keys, namespace: "elevation-tiles")
            DiskDataCache.pin(keys: keys, namespace: "imagery-tiles")

            let south = patch.south
            let west = patch.west
            let north = patch.north
            let east = patch.east
            if (try? await OverpassService.shared.trails(south: south, west: west, north: north, east: east)) != nil {
                let trailKey = OverpassService.cacheKey(south: south, west: west, north: north, east: east)
                DiskDataCache.pin(keys: [trailKey], namespace: "trail-responses")
            }
            isDownloadingOfflineArea = false
            hasOfflineData = true
            statusMessage = "Area saved for offline use — \(jobs.count) tiles pinned"
        }
    }

    func clearOfflineData() {
        DiskDataCache.unpinAll(namespace: "elevation-tiles")
        DiskDataCache.unpinAll(namespace: "imagery-tiles")
        DiskDataCache.unpinAll(namespace: "trail-responses")
        DiskDataCache.clear(namespace: "elevation-tiles")
        DiskDataCache.clear(namespace: "imagery-tiles")
        DiskDataCache.clear(namespace: "trail-responses")
        offlineDownloadProgress = nil
        hasOfflineData = false
        statusMessage = "Offline tile data cleared"
    }

    private func retryImageryLoad(for targetPatch: TerrainPatch) {
        Task {
            for attempt in 1...3 {
                try? await Task.sleep(nanoseconds: UInt64(1_500_000_000 * attempt))
                guard patch?.id == targetPatch.id, usesImagery, imagery == nil else { return }
                if let retry = try? await TerrainImageryLoader.shared.texture(
                    tileX0: targetPatch.tileX0,
                    tileY0: targetPatch.tileY0,
                    tileCount: targetPatch.tileCount,
                    zoom: targetPatch.zoom
                ) {
                    guard patch?.id == targetPatch.id else { return }
                    imagery = retry
                    sceneRevision += 1
                    return
                }
            }
        }
    }

    func resetCamera() {
        cameraResetRevision += 1
    }

    func locateUser() {
        locationService.requestLocation()
        if let coordinate = locationService.currentCoordinate {
            Task {
                await load(center: coordinate, name: "Your location")
            }
        } else {
            statusMessage = "Location permission or a GPS fix is needed"
        }
    }

    func toggleImagery() {
        usesImagery.toggle()
        if !usesImagery {
            imagery = nil
            sceneRevision += 1
            return
        }

        guard imagery == nil, let patch else {
            sceneRevision += 1
            return
        }

        Task {
            statusMessage = "Loading satellite imagery…"
            if let loaded = try? await TerrainImageryLoader.shared.texture(
                tileX0: patch.tileX0,
                tileY0: patch.tileY0,
                tileCount: patch.tileCount,
                zoom: patch.zoom
            ) {
                imagery = loaded
                sceneRevision += 1
                statusMessage = "Satellite imagery enabled"
            } else {
                statusMessage = "Satellite imagery unavailable"
            }
        }
    }

    func toggleRecording() {
        if locationService.isRecording {
            locationService.stopRecording()
            statusMessage = locationService.samples.count > 1 ? "Recording stopped — save it from Route tracking" : "Route recording stopped"
        } else {
            locationService.startRecording()
            statusMessage = "Recording route while Peak Scout is open"
        }
        positionRevision += 1
    }

    func saveRecordedRoute() {
        guard locationService.samples.count > 1 else {
            statusMessage = "Record at least two GPS points before saving"
            return
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d, h:mm a"
        let points = locationService.samples.map {
            RoutePoint(coordinate: $0.coordinate, elevationMeters: $0.altitudeMeters, timestamp: $0.timestamp)
        }
        let route = ImportedRoute(
            name: "Recorded hike \(formatter.string(from: Date()))",
            sourceFilename: "Recorded in Peak Scout",
            segments: [points]
        )
        routeStore.save(route)
        savedRoutes = routeStore.loadRoutes()
        Task {
            await openSavedRoute(route)
        }
    }

    func clearRecording() {
        locationService.clearRecording()
        positionRevision += 1
    }
}
