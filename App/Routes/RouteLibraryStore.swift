import Foundation

final class RouteLibraryStore {
    static let shared = RouteLibraryStore()

    private let fileManager = FileManager.default
    private let fileURL: URL

    private init() {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        fileURL = directory.appendingPathComponent("saved-routes.json")
    }

    func loadRoutes() -> [ImportedRoute] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        return (try? JSONDecoder.routeDecoder.decode([ImportedRoute].self, from: data)) ?? []
    }

    func save(_ route: ImportedRoute) {
        var routes = loadRoutes()
        if let index = routes.firstIndex(where: { $0.id == route.id }) {
            routes[index] = route
        } else {
            routes.insert(route, at: 0)
        }
        persist(routes)
    }

    func delete(id: UUID) {
        persist(loadRoutes().filter { $0.id != id })
    }

    private func persist(_ routes: [ImportedRoute]) {
        do {
            try fileManager.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder.routeEncoder.encode(routes)
            try data.write(to: fileURL, options: .atomic)
        } catch {
            assertionFailure("Could not persist route library: \(error.localizedDescription)")
        }
    }
}

private extension JSONEncoder {
    static var routeEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var routeDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
