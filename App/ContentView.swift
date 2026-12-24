import SwiftUI
import CoreLocation
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var viewModel = TerrainExplorerViewModel()
    @State private var sheetCollapsed = true
    @State private var showRouteImporter = false

    var body: some View {
        ZStack {
            TerrainSceneView(
                patch: viewModel.patch,
                imagery: viewModel.imagery,
                trails: viewModel.trails,
                peaks: viewModel.peaks,
                importedRoute: viewModel.importedRoute,
                selectedTrailID: viewModel.selectedTrailID,
                userCoordinate: viewModel.locationService.currentCoordinate,
                routeFocusCoordinate: viewModel.routeFocusCoordinate,
                trackedCoordinates: viewModel.trackedCoordinates,
                routeBuilderCoordinates: viewModel.routeWaypoints.map(\.coordinate),
                inspection: viewModel.inspection,
                slopeShadingEnabled: viewModel.slopeShadingEnabled,
                sceneRevision: viewModel.sceneRevision,
                positionRevision: viewModel.positionRevision,
                cameraResetRevision: viewModel.cameraResetRevision,
                recenteringEnabled: !viewModel.isRouteBuilderActive,
                onInspect: viewModel.handleTerrainTap,
                onRecenter: viewModel.recenterTerrain,
                onPrefetch: viewModel.prefetchTerrain,
                onLevelOfDetail: viewModel.recenterTerrainWithZoom,
                onCameraAzimuth: { azimuth in
                    viewModel.cameraAzimuth = azimuth
                }
            )
            .ignoresSafeArea()

            LinearGradient(
                colors: [Color.black.opacity(0.42), Color.clear],
                startPoint: .top,
                endPoint: .center
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)

            VStack(spacing: 0) {
                HStack(alignment: .top, spacing: 10) {
                    SearchPanel(viewModel: viewModel)
                    ControlStack(viewModel: viewModel)
                }
                .padding(.horizontal, 12)
                .padding(.top, 8)

                Spacer()

                BottomSheet(viewModel: viewModel, isCollapsed: $sheetCollapsed, showRouteImporter: $showRouteImporter)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
            }

            VStack {
                Spacer()
                HStack {
                    CompassView(azimuth: viewModel.cameraAzimuth)
                        .padding(.leading, 14)
                        .padding(.bottom, 96)
                    Spacer()
                }
            }
            .allowsHitTesting(false)

            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Text("© OpenStreetMap contributors · Imagery: Esri")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.white.opacity(0.55))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.3), in: Capsule())
                        .padding(.trailing, 10)
                        .padding(.bottom, 96)
                }
            }
            .allowsHitTesting(false)

            if viewModel.isLoading && viewModel.patch == nil {
                LoadingOverlay()
                    .allowsHitTesting(false)
            }
        }
        .task {
            await viewModel.loadInitial()
        }
        .onChange(of: viewModel.sheetRevealRequest) { _, _ in
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                sheetCollapsed = false
            }
        }
        .fileImporter(
            isPresented: $showRouteImporter,
            allowedContentTypes: routeImportTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    Task {
                        await viewModel.importRoute(from: url)
                    }
                }
            case .failure(let error):
                viewModel.statusMessage = error.localizedDescription
            }
        }
    }

    private var routeImportTypes: [UTType] {
        [UTType(filenameExtension: "gpx"), UTType(filenameExtension: "tcx"), .xml].compactMap { $0 }
    }
}

private struct SearchPanel: View {
    @ObservedObject var viewModel: TerrainExplorerViewModel

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 0) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Search peaks, parks, trailheads", text: $viewModel.searchText)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit {
                            Task {
                                await viewModel.performSearch()
                            }
                        }
                    if !viewModel.searchText.isEmpty {
                        Button {
                            viewModel.searchText = ""
                            viewModel.searchResults = []
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 12)

                if !viewModel.searchResults.isEmpty {
                    Divider().overlay(Color.white.opacity(0.12))
                    VStack(spacing: 0) {
                        ForEach(viewModel.searchResults) { result in
                            Button {
                                viewModel.select(result)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(result.title)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if !result.subtitle.isEmpty {
                                        Text(result.subtitle)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 10)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(viewModel.presets) { preset in
                        Button(preset.name) {
                            viewModel.selectPreset(preset)
                        }
                        .buttonStyle(PresetButtonStyle())
                    }
                }
                .padding(.horizontal, 2)
            }

            Text(viewModel.statusMessage)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.white.opacity(0.7))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.black.opacity(0.26), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: viewModel.searchText) { _, _ in
            Task {
                try? await Task.sleep(nanoseconds: 350_000_000)
                await viewModel.performSearch()
            }
        }
    }
}

private struct PresetButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.bold))
            .foregroundStyle(.white.opacity(0.86))
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}

private struct CompassView: View {
    let azimuth: Double

    var body: some View {
        ZStack {
            Circle()
                .fill(.ultraThinMaterial)
                .frame(width: 40, height: 40)
            Text("N")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.red)
                .offset(y: -12)
            Image(systemName: "arrowtriangle.up.fill")
                .font(.system(size: 8))
                .foregroundStyle(.white.opacity(0.8))
                .offset(y: 1)
        }
        .frame(width: 40, height: 40)
        .rotationEffect(.radians(azimuth))
    }
}

private struct ControlStack: View {
    @ObservedObject var viewModel: TerrainExplorerViewModel

    var body: some View {
        VStack(spacing: 8) {
            ControlButton(systemName: viewModel.usesImagery ? "photo.fill" : "photo", isActive: viewModel.usesImagery, action: viewModel.toggleImagery)
            ControlButton(systemName: "arrow.counterclockwise", isActive: false, action: viewModel.resetCamera)
            ControlButton(systemName: "location.fill", isActive: false, action: viewModel.locateUser)
            ControlButton(systemName: "mappin.and.ellipse", isActive: viewModel.isRouteBuilderActive, tint: .orange, action: viewModel.toggleRouteBuilder)
            ControlButton(
                systemName: "triangle.fill",
                isActive: viewModel.slopeShadingEnabled,
                tint: .yellow,
                action: { viewModel.slopeShadingEnabled.toggle() }
            )
            ControlButton(
                systemName: viewModel.locationService.isRecording ? "stop.circle.fill" : "record.circle",
                isActive: viewModel.locationService.isRecording,
                tint: viewModel.locationService.isRecording ? .red : .white,
                action: viewModel.toggleRecording
            )
            if viewModel.isDownloadingOfflineArea {
                ZStack {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .scaleEffect(0.85)
                    if let progress = viewModel.offlineDownloadProgress {
                        Text("\(Int(progress * 100))")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .offset(y: 13)
                    }
                }
                .frame(width: 39, height: 39)
            } else {
                ControlButton(
                    systemName: "arrow.down.circle",
                    isActive: viewModel.hasOfflineData,
                    tint: .green,
                    action: viewModel.downloadCurrentArea
                )
            }
            if viewModel.hasOfflineData && !viewModel.isDownloadingOfflineArea {
                ControlButton(systemName: "trash", isActive: false, tint: .red, action: viewModel.clearOfflineData)
            }
        }
        .padding(7)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

private struct ControlButton: View {
    let systemName: String
    let isActive: Bool
    var tint: Color = .white
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(isActive ? tint : Color.white.opacity(0.78))
                .frame(width: 39, height: 39)
                .background(isActive ? tint.opacity(0.18) : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct BottomSheet: View {
    @ObservedObject var viewModel: TerrainExplorerViewModel
    @Binding var isCollapsed: Bool
    @Binding var showRouteImporter: Bool

    private let columns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                    isCollapsed.toggle()
                }
            } label: {
                Capsule()
                    .fill(Color.white.opacity(0.28))
                    .frame(width: 48, height: 5)
                    .padding(.top, 10)
                    .padding(.bottom, 5)
            }
            .buttonStyle(.plain)

            if isCollapsed {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(viewModel.placeName)
                            .font(.headline)
                        Text("\(viewModel.trails.count) trails • \(formattedFeet(viewModel.patch?.maximumElevation ?? 0)) peak")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 17)
                .padding(.bottom, 12)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 15) {
                        header
                        stats
                        RouteImportSection(viewModel: viewModel, showImporter: $showRouteImporter)
                        RouteBuilderSection(viewModel: viewModel)
                        if let profile = viewModel.routeProfile {
                            ElevationProfileView(
                                profile: profile,
                                focusDistanceMeters: viewModel.profileFocusDistanceMeters,
                                analysisMode: $viewModel.analysisMode,
                                onScrub: viewModel.scrubRouteProfile
                            )
                        }
                        if let inspection = viewModel.inspection {
                            InspectionCard(inspection: inspection, onDismiss: viewModel.clearInspection)
                        }
                        TrackingCard(viewModel: viewModel)
                        trailSection
                        attribution
                    }
                    .padding(.horizontal, 17)
                    .padding(.bottom, 16)
                }
                .frame(maxHeight: 500)
            }
        }
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 1))
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("3D SCOUTING AREA")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(Color.green.opacity(0.9))
                    .tracking(1.2)
                Text(viewModel.placeName)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                if let patch = viewModel.patch {
                    Text(coordinateDescription(patch.center))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 12)
            Image(systemName: "mountain.2.fill")
                .font(.title2)
                .foregroundStyle(.green.opacity(0.8))
        }
    }

    private var stats: some View {
        LazyVGrid(columns: columns, spacing: 8) {
            StatCard(value: formattedFeet(viewModel.patch?.maximumElevation ?? 0), label: "Max elev")
            StatCard(value: formattedFeet(viewModel.patch?.reliefMeters ?? 0), label: "Relief")
            StatCard(value: "\(viewModel.trails.count)", label: "Trails")
            StatCard(value: formattedSpan(viewModel.patch?.horizontalSpanMeters ?? 0), label: "Span")
        }
    }

    private var trailSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Mapped trails")
                    .font(.headline)
                Spacer()
                Text("OpenStreetMap")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if viewModel.trails.isEmpty {
                Text("No trails are loaded for this terrain yet. Trail coverage depends on OpenStreetMap contributions in the selected area.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            } else {
                ForEach(Array(viewModel.trails.prefix(12))) { trail in
                    TrailRow(trail: trail, selected: viewModel.selectedTrailID == trail.id) {
                        viewModel.selectTrail(trail)
                    }
                }
                if viewModel.trails.count > 12 {
                    Text("+\(viewModel.trails.count - 12) more trails rendered on the terrain")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var attribution: some View {
        Text("Elevation: Mapzen Terrain Tiles on AWS Open Data. Trails © OpenStreetMap contributors. Imagery: Esri, Maxar, Earthstar Geographics and the GIS community. Route recording is foreground-only in this prototype.")
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct RouteImportSection: View {
    @ObservedObject var viewModel: TerrainExplorerViewModel
    @Binding var showImporter: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Routes")
                    .font(.headline)
                Spacer()
                Button("Sample") {
                    Task {
                        await viewModel.loadSampleRoute()
                    }
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                Button {
                    showImporter = true
                } label: {
                    Label("Import", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.bold))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .background(Color.green.opacity(0.2), in: Capsule())
                        .foregroundStyle(.green)
                }
                .buttonStyle(.plain)
            }

            if let route = viewModel.importedRoute {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        Image(systemName: "point.topleft.down.curvedto.point.bottomright.up")
                            .foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(route.name)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text("\(formattedMiles(route.distanceMeters)) • \(route.points.count) points • \(route.sourceFilename)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                    }
                    HStack(spacing: 12) {
                        Button {
                            viewModel.saveCurrentRoute()
                        } label: {
                            Label("Save", systemImage: "tray.and.arrow.down")
                        }
                        .foregroundStyle(.green)
                        if let exportURL = viewModel.currentRouteExportURL {
                            ShareLink(item: exportURL) {
                                Label("GPX", systemImage: "square.and.arrow.up")
                            }
                            .foregroundStyle(.blue)
                        }
                        Button("Clear") {
                            viewModel.clearImportedRoute()
                        }
                        .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .font(.caption.weight(.bold))
                    .buttonStyle(.plain)
                }
                .padding(10)
                .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            } else {
                Text("Import a GPX or TCX file exported from AllTrails, Gaia, CalTopo, Garmin, or another hiking app. Peak Scout centers the terrain on it and builds its elevation analysis.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }

            if !viewModel.savedRoutes.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Saved library")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    ForEach(Array(viewModel.savedRoutes.prefix(5))) { route in
                        HStack(spacing: 9) {
                            Button {
                                Task {
                                    await viewModel.openSavedRoute(route)
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(route.name)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(formattedMiles(route.distanceMeters)) • \(route.sourceFilename)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            Button {
                                viewModel.deleteSavedRoute(route)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(8)
                        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if viewModel.savedRoutes.count > 5 {
                        Text("+\(viewModel.savedRoutes.count - 5) more saved routes")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}

private struct RouteBuilderSection: View {
    @ObservedObject var viewModel: TerrainExplorerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("Route builder", systemImage: "mappin.and.ellipse")
                    .font(.headline)
                Spacer()
                Button(viewModel.isRouteBuilderActive ? "Done" : "Start") {
                    viewModel.toggleRouteBuilder()
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(viewModel.isRouteBuilderActive ? Color.orange.opacity(0.2) : Color.green.opacity(0.18), in: Capsule())
                .foregroundStyle(viewModel.isRouteBuilderActive ? .orange : .green)
            }

            if viewModel.isRouteBuilderActive || !viewModel.routeWaypoints.isEmpty {
                Text("Tap terrain to add a start point, then end or intermediate points. Build follows mapped trails when a connected path exists; otherwise that leg falls back to a straight line.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Toggle("Loop back to start", isOn: $viewModel.routeBuilderMakesLoop)
                    .font(.caption.weight(.semibold))
                    .controlSize(.mini)

                ForEach(Array(viewModel.routeWaypoints.indices), id: \.self) { index in
                    let waypoint = viewModel.routeWaypoints[index]
                    HStack(spacing: 9) {
                        Text("\(index + 1)")
                            .font(.caption2.weight(.black))
                            .foregroundStyle(.white)
                            .frame(width: 21, height: 21)
                            .background(index == 0 ? Color.green : Color.orange, in: Circle())
                        Text(coordinateDescription(waypoint.coordinate))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            viewModel.moveWaypoint(waypoint, offset: -1)
                        } label: {
                            Image(systemName: "chevron.up")
                        }
                        .disabled(index == 0)
                        Button {
                            viewModel.moveWaypoint(waypoint, offset: 1)
                        } label: {
                            Image(systemName: "chevron.down")
                        }
                        .disabled(index == viewModel.routeWaypoints.count - 1)
                        Button {
                            viewModel.removeWaypoint(waypoint)
                        } label: {
                            Image(systemName: "xmark")
                        }
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                    .padding(8)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                HStack(spacing: 9) {
                    Button {
                        viewModel.buildRouteFromWaypoints()
                    } label: {
                        Label("Build route", systemImage: "checkmark")
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(Color.orange.opacity(0.2), in: Capsule())
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.routeWaypoints.count < 2)

                    Button("Clear") {
                        viewModel.clearWaypoints()
                    }
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .disabled(viewModel.routeWaypoints.isEmpty)
                }
            } else {
                Text("Create a custom hike by tapping waypoints directly on the terrain, reordering them, and routing along mapped trails.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
        }
    }
}

private struct StatCard: View {
    let value: String
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(value)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(label.uppercased())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

private struct InspectionCard: View {
    let inspection: TerrainInspection
    let onDismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Terrain inspection")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss terrain inspection")
            }
            Text("\(formattedFeet(inspection.elevationMeters)) elevation • \(Int(inspection.slopeDegrees.rounded()))° slope • \(coordinateDescription(inspection.coordinate))")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(11)
        .background(Color.green.opacity(0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.green.opacity(0.18), lineWidth: 1))
    }
}

private struct TrackingCard: View {
    @ObservedObject var viewModel: TerrainExplorerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(viewModel.locationService.isRecording ? "Recording route" : "Route tracking")
                        .font(.subheadline.weight(.bold))
                    HStack(spacing: 11) {
                        Label(formattedMiles(viewModel.locationService.recordedDistanceMeters), systemImage: "point.topleft.down.curvedto.point.bottomright.up")
                        Label(formattedFeet(Float(viewModel.locationService.recordedAscentMeters)), systemImage: "arrow.up.right")
                        Label("\(viewModel.locationService.samples.count)", systemImage: "mappin")
                    }
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer()
                Button(viewModel.locationService.isRecording ? "Stop" : "Start") {
                    viewModel.toggleRecording()
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.green.opacity(0.2), in: Capsule())
                .foregroundStyle(.green)
            }

            if !viewModel.locationService.samples.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        viewModel.saveRecordedRoute()
                    } label: {
                        Label("Save recording", systemImage: "tray.and.arrow.down")
                    }
                    .foregroundStyle(.green)
                    .disabled(viewModel.locationService.samples.count < 2)
                    Button("Discard") {
                        viewModel.clearRecording()
                    }
                    .foregroundStyle(.secondary)
                    Spacer()
                }
                .font(.caption.weight(.bold))
                .buttonStyle(.plain)
            }

            if viewModel.importedRoute != nil {
                Toggle("Link to active route", isOn: $viewModel.linksRecordingToImportedRoute)
                    .font(.caption.weight(.semibold))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                if let status = viewModel.routeRecordingStatus() {
                    Text("\(formattedMiles(status.distanceAlongMeters)) along route • \(formattedShortDistance(status.offRouteMeters)) off route")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if viewModel.linksRecordingToImportedRoute {
                    Text("Move within about 500 ft of the imported route to link progress.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(11)
        .background(Color.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }
}

private struct TrailRow: View {
    let trail: Trail
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 99)
                    .fill(selected ? Color.orange : Color(
                        red: Double(trail.sceneColor.x),
                        green: Double(trail.sceneColor.y),
                        blue: Double(trail.sceneColor.z)
                    ))
                    .frame(width: 7, height: 33)
                VStack(alignment: .leading, spacing: 2) {
                    Text(trail.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(trail.difficultyLabel) • \(trail.surface ?? trail.highway)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                Text(formattedMiles(trail.lengthMeters))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(selected ? Color.orange.opacity(0.12) : Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(selected ? Color.orange.opacity(0.58) : Color.white.opacity(0.055), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

private struct LoadingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.28).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .scaleEffect(1.25)
                Text("Building terrain")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(21)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}

private func formattedFeet(_ meters: Float) -> String {
    let feet = Int((Double(meters) * 3.28084).rounded())
    return "\(feet.formatted()) ft"
}

private func formattedShortDistance(_ meters: Double) -> String {
    "\(Int((meters * 3.28084).rounded()).formatted()) ft"
}

private func formattedMiles(_ meters: Double) -> String {
    let miles = meters / 1609.344
    if miles >= 10 {
        return String(format: "%.0f mi", miles)
    }
    return String(format: "%.1f mi", miles)
}

private func formattedSpan(_ meters: Double) -> String {
    formattedMiles(meters)
}

private func coordinateDescription(_ coordinate: CLLocationCoordinate2D) -> String {
    String(format: "%.4f°, %.4f°", coordinate.latitude, coordinate.longitude)
}
