import Foundation
import CoreLocation

struct OverpassResponse: Decodable {
    let elements: [OverpassElement]
}

struct OverpassElement: Decodable {
    let type: String
    let id: Int
    let lat: Double?
    let lon: Double?
    let tags: [String: String]?
    let geometry: [OverpassGeometryPoint]?
}

struct Peak: Identifiable, Hashable {
    let id: String
    let name: String
    let elevationMeters: Double?
    let latitude: Double
    let longitude: Double

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }
}

struct OverpassResult {
    let trails: [Trail]
    let peaks: [Peak]
}

struct OverpassGeometryPoint: Decodable {
    let lat: Double
    let lon: Double
}

enum TrailDataError: LocalizedError {
    case invalidResponse

    var errorDescription: String? {
        "OpenStreetMap trail data could not be loaded."
    }
}

actor OverpassService {
    static let shared = OverpassService()

    private var cache: [String: OverpassResult] = [:]
    private let session = URLSession.shared

    nonisolated static func cacheKey(south: Double, west: Double, north: Double, east: Double) -> String {
        [south, west, north, east].map { String(format: "%.4f", $0) }.joined(separator: ",")
    }

    func trails(south: Double, west: Double, north: Double, east: Double) async throws -> OverpassResult {
        let key = OverpassService.cacheKey(south: south, west: west, north: north, east: east)
        if let cached = cache[key] {
            return cached
        }

        let query = """
        [out:json][timeout:30];
        (
          way["highway"~"^(path|footway|track|bridleway|steps)$"](\(south),\(west),\(north),\(east));
          way["route"="hiking"](\(south),\(west),\(north),\(east));
          node["natural"="peak"]["name"](\(south),\(west),\(north),\(east));
        );
        out geom;
        """

        guard let url = URL(string: "https://overpass.nextgis.com/api/interpreter") else {
            throw TrailDataError.invalidResponse
        }

        var components = URLComponents()
        components.queryItems = [URLQueryItem(name: "data", value: query)]
        guard let body = components.percentEncodedQuery else {
            throw TrailDataError.invalidResponse
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 35
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("PeakScout/0.1", forHTTPHeaderField: "User-Agent")
        request.httpBody = body.data(using: .utf8)

        let data: Data
        do {
            let (networkData, response) = try await session.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse, (200..<300).contains(httpResponse.statusCode) else {
                throw TrailDataError.invalidResponse
            }
            data = networkData
            DiskDataCache.store(networkData, forKey: key, namespace: "trail-responses")
        } catch {
            guard let cachedData = DiskDataCache.data(forKey: key, namespace: "trail-responses") else {
                throw error
            }
            data = cachedData
        }

        let decoded = try JSONDecoder().decode(OverpassResponse.self, from: data)
        let trails = decoded.elements.compactMap { element -> Trail? in
            guard element.type == "way", let geometry = element.geometry, geometry.count > 1 else { return nil }
            let points = geometry.map { TrailPoint(latitude: $0.lat, longitude: $0.lon) }
            let tags = element.tags ?? [:]
            let highway = tags["highway"] ?? "path"
            let rawName = tags["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = rawName?.isEmpty == false ? rawName! : "Unnamed \(highway.replacingOccurrences(of: "_", with: " "))"
            return Trail(
                id: "way/\(element.id)",
                name: name,
                highway: highway,
                sacScale: tags["sac_scale"],
                surface: tags["surface"],
                visibility: tags["trail_visibility"],
                points: points,
                lengthMeters: Trail.length(of: points)
            )
        }
        .sorted { lhs, rhs in
            if lhs.name.hasPrefix("Unnamed") != rhs.name.hasPrefix("Unnamed") {
                return !lhs.name.hasPrefix("Unnamed")
            }
            return lhs.lengthMeters > rhs.lengthMeters
        }

        let peaks = decoded.elements.compactMap { element -> Peak? in
            guard element.type == "node",
                  let lat = element.lat,
                  let lon = element.lon,
                  let rawName = element.tags?["name"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawName.isEmpty else { return nil }
            let elevationText = element.tags?["ele"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let elevation = elevationText.flatMap { Double($0.replacingOccurrences(of: ",", with: "")) }
            return Peak(id: "node/\(element.id)", name: rawName, elevationMeters: elevation, latitude: lat, longitude: lon)
        }
        .sorted { ($0.elevationMeters ?? 0) > ($1.elevationMeters ?? 0) }

        let result = OverpassResult(trails: trails, peaks: peaks)
        if cache.count > 8 {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = result
        return result
    }
}
