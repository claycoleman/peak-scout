import Foundation
import CoreLocation

enum RouteImportError: LocalizedError {
    case unreadableFile
    case noTrackPoints
    case malformedXML

    var errorDescription: String? {
        switch self {
        case .unreadableFile:
            return "The selected route file could not be read."
        case .noTrackPoints:
            return "No GPX or TCX route points were found in that file."
        case .malformedXML:
            return "The selected route file is not valid XML."
        }
    }
}

enum RouteFileParser {
    static func parse(data: Data, filename: String) throws -> ImportedRoute {
        let delegate = RouteXMLDelegate(filename: filename)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw RouteImportError.malformedXML
        }
        return try delegate.makeRoute()
    }
}

private final class RouteXMLDelegate: NSObject, XMLParserDelegate {
    private let filename: String
    private var elementStack: [String] = []
    private var currentText = ""
    private var routeName: String?
    private var segments: [[RoutePoint]] = []
    private var currentSegment: [RoutePoint] = []
    private var currentLatitude: Double?
    private var currentLongitude: Double?
    private var currentElevation: Double?
    private var currentTimestamp: Date?

    init(filename: String) {
        self.filename = filename
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        elementStack.append(elementName)
        currentText = ""

        switch elementName {
        case "trkpt", "rtept":
            currentLatitude = Double(attributeDict["lat"] ?? "")
            currentLongitude = Double(attributeDict["lon"] ?? "")
            currentElevation = nil
            currentTimestamp = nil
        case "Trackpoint":
            currentLatitude = nil
            currentLongitude = nil
            currentElevation = nil
            currentTimestamp = nil
        case "trkseg":
            finishSegment()
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = elementStack.dropLast().last

        switch elementName {
        case "name":
            if routeName == nil, parent == "trk" || parent == "rte" || parent == "Activity", !text.isEmpty {
                routeName = text
            }
        case "ele", "AltitudeMeters":
            currentElevation = Double(text)
        case "LatitudeDegrees":
            currentLatitude = Double(text)
        case "LongitudeDegrees":
            currentLongitude = Double(text)
        case "time", "Time":
            currentTimestamp = parseTimestamp(text)
        case "trkpt", "rtept", "Trackpoint":
            appendCurrentPoint()
        case "trkseg", "Track":
            finishSegment()
        default:
            break
        }

        _ = elementStack.popLast()
        currentText = ""
    }

    func makeRoute() throws -> ImportedRoute {
        finishSegment()
        guard segments.contains(where: { $0.count > 1 }) else {
            throw RouteImportError.noTrackPoints
        }
        return ImportedRoute(
            name: routeName ?? (filename as NSString).deletingPathExtension,
            sourceFilename: filename,
            segments: segments
        )
    }

    private func appendCurrentPoint() {
        guard let latitude = currentLatitude,
              let longitude = currentLongitude,
              abs(latitude) <= 90,
              abs(longitude) <= 180 else {
            resetCurrentPoint()
            return
        }

        currentSegment.append(
            RoutePoint(
                coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
                elevationMeters: currentElevation,
                timestamp: currentTimestamp
            )
        )
        resetCurrentPoint()
    }

    private func finishSegment() {
        if currentSegment.count > 1 {
            segments.append(currentSegment)
        }
        currentSegment.removeAll(keepingCapacity: true)
    }

    private func resetCurrentPoint() {
        currentElevation = nil
        currentTimestamp = nil
    }

    private func parseTimestamp(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) {
            return date
        }
        return ISO8601DateFormatter().date(from: text)
    }
}
