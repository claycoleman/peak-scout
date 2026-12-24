import Foundation

enum GPXExporter {
    static func xml(for route: ImportedRoute) -> String {
        var lines = [
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>",
            "<gpx version=\"1.1\" creator=\"Peak Scout\" xmlns=\"http://www.topografix.com/GPX/1/1\">",
            "  <trk>",
            "    <name>\(escaped(route.name))</name>"
        ]

        let formatter = ISO8601DateFormatter()
        for segment in route.segments {
            lines.append("    <trkseg>")
            for point in segment {
                lines.append("      <trkpt lat=\"\(point.coordinate.latitude)\" lon=\"\(point.coordinate.longitude)\">")
                if let elevation = point.elevationMeters {
                    lines.append("        <ele>\(elevation)</ele>")
                }
                if let timestamp = point.timestamp {
                    lines.append("        <time>\(formatter.string(from: timestamp))</time>")
                }
                lines.append("      </trkpt>")
            }
            lines.append("    </trkseg>")
        }

        lines.append("  </trk>")
        lines.append("</gpx>")
        return lines.joined(separator: "\n")
    }

    static func writeFile(for route: ImportedRoute) throws -> URL {
        let sanitized = route.name
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
            .lowercased()
        let filename = "\(sanitized.isEmpty ? "peak-scout-route" : sanitized)-\(route.id.uuidString.prefix(8)).gpx"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(filename)
        try xml(for: route).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    private static func escaped(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
