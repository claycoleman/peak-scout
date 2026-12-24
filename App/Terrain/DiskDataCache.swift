import Foundation

enum DiskDataCache {
    private static let fileManager = FileManager.default

    static func data(forKey key: String, namespace: String) -> Data? {
        let url = fileURL(forKey: key, namespace: namespace)
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let modificationDate = attributes[.modificationDate] as? Date else {
            return nil
        }
        let pinned = pinnedKeys(namespace: namespace).contains(safeKey(forKey: key))
        guard pinned || modificationDate.timeIntervalSinceNow > -60 * 60 * 24 * 30 else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    static func store(_ data: Data, forKey key: String, namespace: String) {
        let url = fileURL(forKey: key, namespace: namespace)
        do {
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            evictIfNeeded(namespace: namespace)
        } catch {
            assertionFailure("Could not write disk cache: \(error.localizedDescription)")
        }
    }

    private static func fileURL(forKey key: String, namespace: String) -> URL {
        cacheRoot(namespace: namespace).appendingPathComponent(safeKey(forKey: key))
    }

    static func pin(keys: [String], namespace: String) {
        var pinned = pinnedKeys(namespace: namespace)
        for key in keys {
            pinned.insert(safeKey(forKey: key))
        }
        writePinnedKeys(pinned, namespace: namespace)
    }

    static func hasPins(namespace: String) -> Bool {
        !pinnedKeys(namespace: namespace).isEmpty
    }

    static func unpinAll(namespace: String) {
        writePinnedKeys([], namespace: namespace)
    }

    static func clear(namespace: String) {
        let root = cacheRoot(namespace: namespace)
        try? fileManager.removeItem(at: root)
    }

    private static func safeKey(forKey key: String) -> String {
        key.replacingOccurrences(of: "/", with: "_")
    }

    private static func cacheRoot(namespace: String) -> URL {
        let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return root
            .appendingPathComponent("PeakScoutCache", isDirectory: true)
            .appendingPathComponent(namespace, isDirectory: true)
    }

    private static func pinsURL(namespace: String) -> URL {
        cacheRoot(namespace: namespace).appendingPathComponent("pins.json")
    }

    private static func pinnedKeys(namespace: String) -> Set<String> {
        guard let data = try? Data(contentsOf: pinsURL(namespace: namespace)),
              let keys = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(keys)
    }

    private static func writePinnedKeys(_ keys: Set<String>, namespace: String) {
        do {
            try fileManager.createDirectory(at: cacheRoot(namespace: namespace), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(Array(keys))
            try data.write(to: pinsURL(namespace: namespace), options: .atomic)
        } catch {
            assertionFailure("Could not write pin manifest: \(error.localizedDescription)")
        }
    }

    private static func evictIfNeeded(namespace: String) {
        let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PeakScoutCache", isDirectory: true)
            .appendingPathComponent(namespace, isDirectory: true)
        guard let root,
              let files = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else {
            return
        }

        let pinned = pinnedKeys(namespace: namespace)
        var entries: [(url: URL, size: Int, date: Date)] = []
        var totalSize = 0
        for url in files {
            guard url.lastPathComponent != "pins.json", !pinned.contains(url.lastPathComponent) else { continue }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
            let size = values.fileSize ?? 0
            totalSize += size
            entries.append((url, size, values.contentModificationDate ?? .distantPast))
        }

        let maximumBytes = 180 * 1024 * 1024
        guard totalSize > maximumBytes else { return }
        for entry in entries.sorted(by: { $0.date < $1.date }) {
            try? fileManager.removeItem(at: entry.url)
            totalSize -= entry.size
            if totalSize <= maximumBytes {
                break
            }
        }
    }
}
