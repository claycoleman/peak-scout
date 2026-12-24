import Foundation

enum DiskDataCache {
    private static let fileManager = FileManager.default

    static func data(forKey key: String, namespace: String) -> Data? {
        let url = fileURL(forKey: key, namespace: namespace)
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              let modificationDate = attributes[.modificationDate] as? Date,
              modificationDate.timeIntervalSinceNow > -60 * 60 * 24 * 30 else {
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
        let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let safeKey = key.replacingOccurrences(of: "/", with: "_")
        return root
            .appendingPathComponent("PeakScoutCache", isDirectory: true)
            .appendingPathComponent(namespace, isDirectory: true)
            .appendingPathComponent(safeKey)
    }

    private static func evictIfNeeded(namespace: String) {
        let root = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("PeakScoutCache", isDirectory: true)
            .appendingPathComponent(namespace, isDirectory: true)
        guard let root,
              let files = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else {
            return
        }

        var entries: [(url: URL, size: Int, date: Date)] = []
        var totalSize = 0
        for url in files {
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
