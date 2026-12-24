import Foundation
import CoreLocation

enum ElevationAnalysisMode: String, CaseIterable, Identifiable {
    case total
    case meaningful
    case major

    var id: String { rawValue }

    var title: String {
        switch self {
        case .total: return "Total"
        case .meaningful: return "Meaningful"
        case .major: return "Big climbs"
        }
    }

    var reversalThresholdMeters: Double {
        switch self {
        case .total: return 3
        case .meaningful: return 18
        case .major: return 45
        }
    }

    var explanation: String {
        switch self {
        case .total: return "Counts nearly every continuous rise and dip."
        case .meaningful: return "Filters out small rolling noise under about 59 ft."
        case .major: return "Emphasizes substantial climbs and descents over about 148 ft."
        }
    }
}

struct RouteProfilePoint: Hashable {
    let distanceMeters: Double
    let elevationMeters: Double
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: RouteProfilePoint, rhs: RouteProfilePoint) -> Bool {
        lhs.distanceMeters == rhs.distanceMeters &&
        lhs.elevationMeters == rhs.elevationMeters &&
        lhs.coordinate.latitude == rhs.coordinate.latitude &&
        lhs.coordinate.longitude == rhs.coordinate.longitude
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(distanceMeters)
        hasher.combine(elevationMeters)
        hasher.combine(coordinate.latitude)
        hasher.combine(coordinate.longitude)
    }
}

struct RouteSection: Identifiable, Hashable {
    let id = UUID()
    let startDistanceMeters: Double
    let endDistanceMeters: Double
    let gainMeters: Double
    let lossMeters: Double
    let averageGradePercent: Double
    let kind: Kind
    let strenuousness: Strenuousness

    enum Kind: String, Hashable {
        case climb
        case descent
        case rolling
    }

    enum Strenuousness: String, Hashable {
        case easy
        case moderate
        case hard
        case severe
    }

    var distanceMeters: Double {
        endDistanceMeters - startDistanceMeters
    }

    var elevationChangeMeters: Double {
        gainMeters - lossMeters
    }

    static func == (lhs: RouteSection, rhs: RouteSection) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

struct RouteProfile {
    let points: [RouteProfilePoint]
    let totalDistanceMeters: Double
    let ascentMeters: Double
    let descentMeters: Double
    let sections: [RouteSection]
    let mode: ElevationAnalysisMode

    var maximumElevationMeters: Double {
        points.map(\.elevationMeters).max() ?? 0
    }

    var minimumElevationMeters: Double {
        points.map(\.elevationMeters).min() ?? 0
    }

    func point(atDistance distance: Double) -> RouteProfilePoint? {
        guard let first = points.first, let last = points.last else { return nil }
        if distance <= first.distanceMeters { return first }
        if distance >= last.distanceMeters { return last }

        var lower = 0
        var upper = points.count - 1
        while upper - lower > 1 {
            let middle = (lower + upper) / 2
            if points[middle].distanceMeters < distance {
                lower = middle
            } else {
                upper = middle
            }
        }

        let a = points[lower]
        let b = points[upper]
        let span = max(b.distanceMeters - a.distanceMeters, 0.001)
        let amount = (distance - a.distanceMeters) / span
        return RouteProfilePoint(
            distanceMeters: distance,
            elevationMeters: a.elevationMeters + (b.elevationMeters - a.elevationMeters) * amount,
            coordinate: CLLocationCoordinate2D(
                latitude: a.coordinate.latitude + (b.coordinate.latitude - a.coordinate.latitude) * amount,
                longitude: a.coordinate.longitude + (b.coordinate.longitude - a.coordinate.longitude) * amount
            )
        )
    }
}

enum RouteAnalyzer {
    static func analyze(route: ImportedRoute, patch: TerrainPatch?, mode: ElevationAnalysisMode, targetSpacingMeters: Double = 35) -> RouteProfile? {
        var sampled: [RouteProfilePoint] = []
        var routeDistance = 0.0

        for segment in route.segments where segment.count > 1 {
            let segmentPoints = resample(segment: segment, patch: patch, startDistance: routeDistance, spacing: targetSpacingMeters)
            guard !segmentPoints.isEmpty else { continue }
            sampled.append(contentsOf: segmentPoints)
            routeDistance = segmentPoints.last?.distanceMeters ?? routeDistance
        }

        guard sampled.count > 1 else { return nil }
        let smoothedElevations = smooth(sampled.map(\.elevationMeters), radius: 2)
        sampled = zip(sampled, smoothedElevations).map { point, elevation in
            RouteProfilePoint(distanceMeters: point.distanceMeters, elevationMeters: elevation, coordinate: point.coordinate)
        }

        let totals = ascentDescent(elevations: smoothedElevations, reversalThreshold: mode.reversalThresholdMeters)
        let sections = makeSections(points: sampled, threshold: mode.reversalThresholdMeters)

        return RouteProfile(
            points: sampled,
            totalDistanceMeters: routeDistance,
            ascentMeters: totals.ascent,
            descentMeters: totals.descent,
            sections: sections,
            mode: mode
        )
    }

    private static func resample(segment: [RoutePoint], patch: TerrainPatch?, startDistance: Double, spacing: Double) -> [RouteProfilePoint] {
        guard let first = segment.first else { return [] }
        var result = [
            RouteProfilePoint(
                distanceMeters: startDistance,
                elevationMeters: elevation(for: first, patch: patch),
                coordinate: first.coordinate
            )
        ]
        var traveled = 0.0
        var nextTarget = spacing

        for index in 1..<segment.count {
            let start = segment[index - 1]
            let end = segment[index]
            let legDistance = GeoMath.distanceMeters(from: start.coordinate, to: end.coordinate)
            guard legDistance > 0.1 else { continue }

            while traveled + legDistance >= nextTarget {
                let amount = (nextTarget - traveled) / legDistance
                let coordinate = interpolate(start.coordinate, end.coordinate, amount: amount)
                let elevation = interpolatedElevation(start: start, end: end, amount: amount, coordinate: coordinate, patch: patch)
                result.append(RouteProfilePoint(distanceMeters: startDistance + nextTarget, elevationMeters: elevation, coordinate: coordinate))
                nextTarget += spacing
            }
            traveled += legDistance
        }

        if let last = segment.last, let lastSample = result.last {
            let endDistance = startDistance + traveled
            if endDistance - lastSample.distanceMeters > 1 {
                result.append(
                    RouteProfilePoint(
                        distanceMeters: endDistance,
                        elevationMeters: elevation(for: last, patch: patch),
                        coordinate: last.coordinate
                    )
                )
            }
        }
        return result
    }

    private static func elevation(for point: RoutePoint, patch: TerrainPatch?) -> Double {
        if let elevation = point.elevationMeters {
            return elevation
        }
        if let patch, let uv = patch.normalizedUV(for: point.coordinate) {
            return Double(patch.elevation(atNormalizedUV: uv))
        }
        return 0
    }

    private static func interpolatedElevation(start: RoutePoint, end: RoutePoint, amount: Double, coordinate: CLLocationCoordinate2D, patch: TerrainPatch?) -> Double {
        if let a = start.elevationMeters, let b = end.elevationMeters {
            return a + (b - a) * amount
        }
        if let patch, let uv = patch.normalizedUV(for: coordinate) {
            return Double(patch.elevation(atNormalizedUV: uv))
        }
        return elevation(for: start, patch: patch) + (elevation(for: end, patch: patch) - elevation(for: start, patch: patch)) * amount
    }

    private static func interpolate(_ start: CLLocationCoordinate2D, _ end: CLLocationCoordinate2D, amount: Double) -> CLLocationCoordinate2D {
        CLLocationCoordinate2D(
            latitude: start.latitude + (end.latitude - start.latitude) * amount,
            longitude: start.longitude + (end.longitude - start.longitude) * amount
        )
    }

    private static func smooth(_ values: [Double], radius: Int) -> [Double] {
        guard values.count > radius * 2 else { return values }
        return values.indices.map { index in
            let lower = max(0, index - radius)
            let upper = min(values.count - 1, index + radius)
            return values[lower...upper].reduce(0, +) / Double(upper - lower + 1)
        }
    }

    private static func ascentDescent(elevations: [Double], reversalThreshold: Double) -> (ascent: Double, descent: Double) {
        guard let firstElevation = elevations.first else { return (0, 0) }
        var anchor = firstElevation
        var extreme = firstElevation
        var minimum = firstElevation
        var maximum = firstElevation
        var direction = 0
        var ascent = 0.0
        var descent = 0.0

        for elevation in elevations.dropFirst() {
            minimum = min(minimum, elevation)
            maximum = max(maximum, elevation)

            if direction == 0 {
                if elevation - minimum >= reversalThreshold {
                    direction = 1
                    anchor = minimum
                    extreme = elevation
                } else if maximum - elevation >= reversalThreshold {
                    direction = -1
                    anchor = maximum
                    extreme = elevation
                }
            } else if direction == 1 {
                if elevation > extreme {
                    extreme = elevation
                } else if extreme - elevation >= reversalThreshold {
                    ascent += max(0, extreme - anchor)
                    direction = -1
                    anchor = extreme
                    extreme = elevation
                }
            } else {
                if elevation < extreme {
                    extreme = elevation
                } else if elevation - extreme >= reversalThreshold {
                    descent += max(0, anchor - extreme)
                    direction = 1
                    anchor = extreme
                    extreme = elevation
                }
            }
        }

        if direction == 1 {
            ascent += max(0, extreme - anchor)
        } else if direction == -1 {
            descent += max(0, anchor - extreme)
        }
        return (ascent, descent)
    }

    private static func makeSections(points: [RouteProfilePoint], threshold: Double) -> [RouteSection] {
        guard points.count > 2 else { return [] }
        var boundaries = [0]
        var direction = 0
        var extremeIndex = 0
        var anchorIndex = 0

        for index in 1..<points.count {
            let elevation = points[index].elevationMeters
            let anchorElevation = points[anchorIndex].elevationMeters
            let extremeElevation = points[extremeIndex].elevationMeters

            if direction == 0 {
                if elevation - anchorElevation >= threshold {
                    direction = 1
                    extremeIndex = index
                } else if anchorElevation - elevation >= threshold {
                    direction = -1
                    extremeIndex = index
                }
            } else if direction == 1 {
                if elevation > extremeElevation {
                    extremeIndex = index
                } else if extremeElevation - elevation >= threshold {
                    boundaries.append(extremeIndex)
                    direction = -1
                    anchorIndex = extremeIndex
                    extremeIndex = index
                }
            } else {
                if elevation < extremeElevation {
                    extremeIndex = index
                } else if elevation - extremeElevation >= threshold {
                    boundaries.append(extremeIndex)
                    direction = 1
                    anchorIndex = extremeIndex
                    extremeIndex = index
                }
            }
        }

        if let lastExtreme = boundaries.last, lastExtreme != extremeIndex {
            boundaries.append(extremeIndex)
        }
        if boundaries.last != points.count - 1 {
            boundaries.append(points.count - 1)
        }

        var sections: [RouteSection] = []
        for index in 1..<boundaries.count {
            let startIndex = boundaries[index - 1]
            let endIndex = boundaries[index]
            guard endIndex > startIndex else { continue }
            let slice = Array(points[startIndex...endIndex])
            guard let first = slice.first, let last = slice.last else { continue }
            var gain = 0.0
            var loss = 0.0
            for pointIndex in 1..<slice.count {
                let delta = slice[pointIndex].elevationMeters - slice[pointIndex - 1].elevationMeters
                if delta > 0 { gain += delta } else { loss += abs(delta) }
            }
            let distance = max(last.distanceMeters - first.distanceMeters, 1)
            let net = last.elevationMeters - first.elevationMeters
            let grade = net / distance * 100
            let kind: RouteSection.Kind
            if net > threshold * 0.45 {
                kind = .climb
            } else if net < -threshold * 0.45 {
                kind = .descent
            } else {
                kind = .rolling
            }
            let gainPerKilometer = gain / max(distance / 1000, 0.001)
            let positiveGrade = max(0, grade)
            let strenuousness: RouteSection.Strenuousness
            if positiveGrade >= 13 || gainPerKilometer >= 190 {
                strenuousness = .severe
            } else if positiveGrade >= 8 || gainPerKilometer >= 115 {
                strenuousness = .hard
            } else if positiveGrade >= 4 || gainPerKilometer >= 55 {
                strenuousness = .moderate
            } else {
                strenuousness = .easy
            }

            sections.append(
                RouteSection(
                    startDistanceMeters: first.distanceMeters,
                    endDistanceMeters: last.distanceMeters,
                    gainMeters: gain,
                    lossMeters: loss,
                    averageGradePercent: grade,
                    kind: kind,
                    strenuousness: strenuousness
                )
            )
        }
        return sections
    }
}
