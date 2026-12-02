import Foundation
import ImageIOKit

/// A position as text, to and from the system pasteboard: Copy Location writes decimal degrees
/// ("48.858400, 2.294500"), which Maps, a search engine or a message take as is; Paste Location reads
/// what other apps copy:
/// - decimal degrees, latitude first, with or without a degree sign and hemisphere letters
///   ("48.8584, 2.2945", "48.8584° N, 2.2945° E", "-33.86 151.21"), or longitude first when the
///   letters say so ("2.2945 E, 48.8584 N");
/// - degrees, minutes and seconds ("48°51'30.2"N 2°17'40.2"E");
/// - links of Apple Maps (`ll`, `coordinate`, `q`…), of Google Maps (`@lat,lon` in the path, `q`,
///   `query`…) and `geo:` URIs. A short link (maps.apple/p/…) names no position: it is not read.
///
/// The whole text must be a position, so that a sentence holding two numbers is never taken for one.
nonisolated enum CoordinateText {
    /// The text Copy Location writes: decimal degrees to a tenth of a meter, latitude first, with a
    /// period whatever the locale, as maps expect.
    static func string(for location: GeoCoordinate) -> String {
        String(format: "%.6f, %.6f", location.latitude, location.longitude)
    }

    /// The position the text gives, or nil when it is anything else.
    static func coordinate(in text: String) -> GeoCoordinate? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count < 2048 else { return nil }
        if let link = URLComponents(string: trimmed), let scheme = link.scheme?.lowercased() {
            return coordinate(inLink: link, scheme: scheme)
        }
        return pair(in: trimmed)
    }

    // MARK: - Links

    /// The query items that hold a position in the links of Apple Maps and Google Maps, by priority:
    /// `sll` and `center` are where the map looks, after the place itself.
    private static let linkKeys = ["coordinate", "ll", "q", "query", "destination", "daddr", "sll", "center"]

    private static func coordinate(inLink link: URLComponents, scheme: String) -> GeoCoordinate? {
        switch scheme {
        case "geo":
            // geo:48.8584,2.2945,35;u=10?q=… : the altitude and the parameters are left out.
            let numbers = link.path.split(separator: ";").first?.split(separator: ",").prefix(2).joined(separator: ",")
            return numbers.flatMap { pair(in: $0) }
        case "http", "https", "maps":
            let items = link.queryItems ?? []
            for key in linkKeys {
                if let value = items.first(where: { $0.name.lowercased() == key })?.value, let found = pair(in: value) {
                    return found
                }
            }
            // Google Maps: …/maps/place/Eiffel+Tower/@48.8584,2.2945,17z/…
            if let match = link.path.firstMatch(of: #/@([-+]?\d{1,3}(?:\.\d+)?),([-+]?\d{1,3}(?:\.\d+)?)/#) {
                return pair(in: "\(match.1),\(match.2)")
            }
            return nil
        default:
            return nil
        }
    }

    // MARK: - Text

    /// The number of one coordinate: degrees, then optional minutes and seconds. Three captures. The
    /// degrees can't be followed by another digit, so that one number is never read as two.
    private static let number = #"([-+]?\d{1,3}(?:\.\d+)?)(?![\d.])\s*(?:°|º|deg)?"#
        + #"(?:\s*(\d{1,2}(?:\.\d+)?)\s*['′’])?"#
        + #"(?:\s*(\d{1,2}(?:\.\d+)?)\s*(?:"|″|”|''|’’))?"#

    /// Two coordinates and what may part them, nothing else; the hemisphere letters all before their
    /// numbers ("N 48.8 E 2.2") or all after ("48.8 N 2.2 E"), else a letter between the two numbers
    /// can't be told apart. Four captures per coordinate.
    private static func pairPattern(lettersBefore: Bool) -> String {
        let component = lettersBefore ? #"([NSEW])?\s*"# + number : number + #"\s*([NSEW])?"#
        return #"^\s*"# + component + #"\s*[,;]?\s*"# + component + #"\s*$"#
    }

    private static func pair(in text: some StringProtocol) -> GeoCoordinate? {
        for lettersBefore in [false, true] {
            guard let regex = try? Regex(pairPattern(lettersBefore: lettersBefore)).ignoresCase(),
                  let match = try? regex.wholeMatch(in: String(text)) else { continue }
            var captures = match.output.dropFirst().map { $0.substring.map(String.init) }
            guard captures.count == 8 else { return nil }
            if lettersBefore {
                // As the letters-after form lists them: degrees, minutes, seconds, letter.
                captures = [captures[1], captures[2], captures[3], captures[0], captures[5], captures[6], captures[7], captures[4]]
            }
            return pair(Component(captures[0 ..< 4]), Component(captures[4 ..< 8]))
        }
        return nil
    }

    private static func pair(_ first: Component?, _ second: Component?) -> GeoCoordinate? {
        guard let first, let second else { return nil }
        // Latitude first, unless the letters say otherwise.
        let (latitude, longitude) = first.isLongitude || second.isLatitude ? (second, first) : (first, second)
        guard !latitude.isLongitude, !longitude.isLatitude,
              abs(latitude.value) <= 90, abs(longitude.value) <= 180 else { return nil }
        return GeoCoordinate(latitude: latitude.value, longitude: longitude.value)
    }

    /// One coordinate as read: its signed value in degrees, and which axis its letter names.
    private struct Component {
        var value: Double
        var hemisphere: Character?

        /// Degrees, minutes, seconds and hemisphere letter, as captured.
        init?(_ captures: ArraySlice<String?>) {
            let parts = Array(captures)
            guard let degreesText = parts[0], let degrees = Double(degreesText) else { return nil }
            let minutes = parts[1].flatMap(Double.init) ?? 0
            let seconds = parts[2].flatMap(Double.init) ?? 0
            guard minutes < 60, seconds < 60 else { return nil }
            // Minutes and seconds go with whole degrees only.
            if parts[1] != nil || parts[2] != nil, degrees.rounded() != degrees {
                return nil
            }
            var magnitude = abs(degrees) + minutes / 60 + seconds / 3600
            hemisphere = parts[3]?.uppercased().first
            let isNegative = degreesText.hasPrefix("-")
            if hemisphere == "S" || hemisphere == "W" {
                // "-48 S" says south twice; a sign and a letter that disagree say nothing clear.
                magnitude = -magnitude
            } else if isNegative {
                if hemisphere != nil {
                    return nil
                }
                magnitude = -magnitude
            }
            value = magnitude
        }

        var isLatitude: Bool {
            hemisphere == "N" || hemisphere == "S"
        }

        var isLongitude: Bool {
            hemisphere == "E" || hemisphere == "W"
        }
    }
}
