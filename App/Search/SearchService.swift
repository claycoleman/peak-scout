import Foundation
import CoreLocation
import MapKit

struct PlaceSearchResult: Identifiable, Hashable {
    let id = UUID()
    let title: String
    let subtitle: String
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: PlaceSearchResult, rhs: PlaceSearchResult) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

enum SearchError: LocalizedError {
    case noResults

    var errorDescription: String? {
        "No matching places were found."
    }
}

final class SearchService {
    func search(query: String, near coordinate: CLLocationCoordinate2D) async throws -> [PlaceSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = trimmed
        request.region = MKCoordinateRegion(
            center: coordinate,
            latitudinalMeters: 250_000,
            longitudinalMeters: 250_000
        )
        request.resultTypes = [.pointOfInterest, .address]

        return try await withCheckedThrowingContinuation { continuation in
            let search = MKLocalSearch(request: request)
            search.start { response, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }

                let results = (response?.mapItems ?? []).prefix(7).map { item in
                    PlaceSearchResult(
                        title: item.name ?? trimmed,
                        subtitle: item.placemark.title ?? "",
                        coordinate: item.placemark.coordinate
                    )
                }
                continuation.resume(returning: Array(results))
            }
        }
    }
}
