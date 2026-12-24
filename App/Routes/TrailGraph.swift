import Foundation
import CoreLocation

struct TrailGraph {
    struct NodeKey: Hashable {
        let latitudeE6: Int
        let longitudeE6: Int

        init(coordinate: CLLocationCoordinate2D) {
            latitudeE6 = Int((coordinate.latitude * 1_000_000).rounded())
            longitudeE6 = Int((coordinate.longitude * 1_000_000).rounded())
        }
    }

    struct Edge: Hashable {
        let to: NodeKey
        let distanceMeters: Double
    }

    private let coordinates: [NodeKey: CLLocationCoordinate2D]
    private let adjacency: [NodeKey: [Edge]]

    init(trails: [Trail]) {
        var coordinates: [NodeKey: CLLocationCoordinate2D] = [:]
        var adjacency: [NodeKey: [Edge]] = [:]

        func addEdge(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D) {
            let startKey = NodeKey(coordinate: start)
            let endKey = NodeKey(coordinate: end)
            guard startKey != endKey else { return }
            let distance = GeoMath.distanceMeters(from: start, to: end)
            coordinates[startKey] = start
            coordinates[endKey] = end
            adjacency[startKey, default: []].append(Edge(to: endKey, distanceMeters: distance))
            adjacency[endKey, default: []].append(Edge(to: startKey, distanceMeters: distance))
        }

        for trail in trails {
            let points = trail.points.map(\.coordinate)
            guard points.count > 1 else { continue }
            for index in 1..<points.count {
                addEdge(from: points[index - 1], to: points[index])
            }
        }

        self.coordinates = coordinates
        self.adjacency = adjacency
    }

    var isEmpty: Bool {
        coordinates.isEmpty
    }

    func route(from start: CLLocationCoordinate2D, to end: CLLocationCoordinate2D, maximumSnapMeters: Double = 150) -> [CLLocationCoordinate2D]? {
        guard let startMatch = nearestNode(to: start), let endMatch = nearestNode(to: end),
              startMatch.distanceMeters <= maximumSnapMeters,
              endMatch.distanceMeters <= maximumSnapMeters else {
            return nil
        }

        guard var pathKeys = shortestPath(from: startMatch.key, to: endMatch.key) else {
            return nil
        }

        var route: [CLLocationCoordinate2D] = [start]
        if pathKeys.first == startMatch.key {
            pathKeys.removeFirst()
        }
        route.append(contentsOf: pathKeys.compactMap { coordinates[$0] })
        if let last = route.last, GeoMath.distanceMeters(from: last, to: end) > 1 {
            route.append(end)
        } else if route.count == 1 {
            route.append(end)
        }
        return route
    }

    private func nearestNode(to coordinate: CLLocationCoordinate2D) -> (key: NodeKey, distanceMeters: Double)? {
        var best: (key: NodeKey, distanceMeters: Double)?
        for (key, nodeCoordinate) in coordinates {
            let distance = GeoMath.distanceMeters(from: coordinate, to: nodeCoordinate)
            if distance < (best?.distanceMeters ?? .greatestFiniteMagnitude) {
                best = (key, distance)
            }
        }
        return best
    }

    private func shortestPath(from start: NodeKey, to end: NodeKey) -> [NodeKey]? {
        if start == end {
            return [start]
        }

        var distances: [NodeKey: Double] = [start: 0]
        var previous: [NodeKey: NodeKey] = [:]
        var heap = DistanceHeap()
        heap.insert(start, distance: 0)

        while let entry = heap.popMinimum() {
            if entry.distance > (distances[entry.key] ?? .infinity) {
                continue
            }
            if entry.key == end {
                break
            }
            for edge in adjacency[entry.key] ?? [] {
                let candidate = entry.distance + edge.distanceMeters
                if candidate < (distances[edge.to] ?? .infinity) {
                    distances[edge.to] = candidate
                    previous[edge.to] = entry.key
                    heap.insert(edge.to, distance: candidate)
                }
            }
        }

        guard distances[end] != nil else { return nil }
        var reversed: [NodeKey] = []
        var current: NodeKey? = end
        while let key = current {
            reversed.append(key)
            current = previous[key]
        }
        return reversed.reversed()
    }
}

private struct DistanceHeap {
    private var keys: [TrailGraph.NodeKey] = []
    private var distances: [Double] = []

    var isEmpty: Bool {
        keys.isEmpty
    }

    mutating func insert(_ key: TrailGraph.NodeKey, distance: Double) {
        keys.append(key)
        distances.append(distance)
        siftUp(keys.count - 1)
    }

    mutating func popMinimum() -> (key: TrailGraph.NodeKey, distance: Double)? {
        guard !keys.isEmpty else { return nil }
        let result = (keys[0], distances[0])
        let lastKey = keys.removeLast()
        let lastDistance = distances.removeLast()
        if !keys.isEmpty {
            keys[0] = lastKey
            distances[0] = lastDistance
            siftDown(0)
        }
        return result
    }

    private mutating func siftUp(_ index: Int) {
        var child = index
        while child > 0 {
            let parent = (child - 1) / 2
            guard distances[child] < distances[parent] else { return }
            keys.swapAt(child, parent)
            distances.swapAt(child, parent)
            child = parent
        }
    }

    private mutating func siftDown(_ index: Int) {
        var parent = index
        while true {
            let left = parent * 2 + 1
            let right = left + 1
            var smallest = parent
            if left < distances.count, distances[left] < distances[smallest] {
                smallest = left
            }
            if right < distances.count, distances[right] < distances[smallest] {
                smallest = right
            }
            guard smallest != parent else { return }
            keys.swapAt(parent, smallest)
            distances.swapAt(parent, smallest)
            parent = smallest
        }
    }
}
