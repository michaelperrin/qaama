import CryptoKit
import Foundation
import ImageIOKit

/// The `<image>.qaama` file next to a photo: the portable truth about what the user decided
/// (identity, favorite, rating, flag, keywords, corrected capture date and location, edit recipe). See `docs/catalogue.md` §5.
///
/// Serialized by hand with `JSONSerialization` so the recipe, owned by another package, is embedded
/// as a JSON object rather than an opaque string. No backward compatibility while the app is young:
/// files without the current structure are reported as malformed.
public nonisolated struct Sidecar: Hashable, Sendable {
    public static let currentVersion = 2

    public var id: UUID
    public var isFavorite: Bool
    public var rating: Int
    public var flag: ItemFlag
    public var keywords: [String]
    /// The capture date the user corrected, to the second; nil leaves the one in the image's header.
    /// The image itself is never rewritten: exports carry the correction.
    public var captureDate: Date? {
        didSet { captureDate = captureDate.map(Self.wholeSeconds) }
    }

    /// Where the user said the photo was taken, or that it has no location; nil leaves the position
    /// in the image's header, if any. As for the date, the image is never rewritten.
    public var location: LocationCorrection?

    /// The edit recipe as JSON (an object), or nil when the photo has no edit.
    public var recipeData: Data?

    /// The snapshots of the edit (named versions of it) as JSON (an object), or nil when the photo
    /// has none. Apart from the recipe: they stay when the photo is reverted to its original.
    public var snapshotData: Data?

    public init(id: UUID = UUID(), isFavorite: Bool = false, rating: Int = 0, flag: ItemFlag = .none, keywords: [String] = [], captureDate: Date? = nil,
                location: LocationCorrection? = nil, recipeData: Data? = nil, snapshotData: Data? = nil)
    {
        self.id = id
        self.isFavorite = isFavorite
        self.rating = min(max(rating, 0), 5)
        self.flag = flag
        self.keywords = keywords
        self.captureDate = captureDate.map(Self.wholeSeconds)
        self.location = location
        self.recipeData = recipeData
        self.snapshotData = snapshotData
    }

    /// What tells this recipe from another (`recipeDigest(of:)`), nil without an edit.
    public var recipeDigest: String? {
        recipeData.map(Self.recipeDigest)
    }

    /// A digest of a recipe as the sidecar spells it, keys sorted: equal recipes give equal digests,
    /// whether read from a file or just made by the editor.
    public static func recipeDigest(of recipeData: Data) -> String {
        let object = try? JSONSerialization.jsonObject(with: recipeData) as? [String: Any]
        let bytes = object.flatMap { try? canonical($0) } ?? recipeData
        return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
    }

    /// True when nothing is worth keeping: the file should then be deleted, not written.
    public var isEmpty: Bool {
        !isFavorite && rating == 0 && flag == .none && keywords.isEmpty && captureDate == nil && location == nil && recipeData == nil
            && snapshotData == nil
    }

    /// EXIF dates stop at the second, and so does the sidecar's spelling of them.
    private static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSinceReferenceDate: date.timeIntervalSinceReferenceDate.rounded(.down))
    }

    public enum ReadError: Error, LocalizedError, Equatable {
        case malformed(URL)
        case unsupportedVersion(Int)

        public var errorDescription: String? {
            switch self {
            case let .malformed(url): "The sidecar “\(url.lastPathComponent)” isn't valid."
            case let .unsupportedVersion(version): "This sidecar was written by a newer Qaama (format \(version))."
            }
        }
    }

    // MARK: - Files

    public static func url(for imageURL: URL) -> URL {
        EditingFormat.sidecarURL(for: imageURL)
    }

    /// Reads the sidecar of an image, or nil when there is none.
    public static func read(forImageAt imageURL: URL) throws -> Sidecar? {
        let url = url(for: imageURL)
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else { return nil }
        return try Sidecar(data: Data(contentsOf: url), url: url)
    }

    /// Writes the sidecar next to the image, or removes it when there is nothing to keep.
    public func write(forImageAt imageURL: URL) throws {
        let url = Self.url(for: imageURL)
        if isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try jsonData().write(to: url, options: .atomic)
        }
    }

    // MARK: - JSON

    public init(data: Data, url: URL? = nil) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ReadError.malformed(url ?? URL(filePath: "/"))
        }
        let version = object["version"] as? Int ?? 0
        guard version <= Self.currentVersion else { throw ReadError.unsupportedVersion(version) }
        guard let idString = object["id"] as? String, let id = UUID(uuidString: idString) else {
            throw ReadError.malformed(url ?? URL(filePath: "/"))
        }
        let recipe = try (object["recipe"] as? [String: Any]).map(Self.canonical)
        try self.init(
            id: id,
            isFavorite: object["favorite"] as? Bool ?? false,
            rating: object["rating"] as? Int ?? 0,
            flag: ItemFlag(sidecarName: object["flag"] as? String),
            keywords: object["keywords"] as? [String] ?? [],
            captureDate: (object["captureDate"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) },
            location: Self.locationCorrection(object["location"]),
            recipeData: recipe,
            snapshotData: (object["snapshots"] as? [String: Any]).map(Self.canonical)
        )
    }

    public func jsonData() throws -> Data {
        var object: [String: Any] = [
            "version": Self.currentVersion,
            "id": id.uuidString,
        ]
        if isFavorite {
            object["favorite"] = true
        }
        if rating != 0 {
            object["rating"] = rating
        }
        if flag != .none {
            object["flag"] = flag.sidecarName
        }
        if !keywords.isEmpty {
            object["keywords"] = keywords
        }
        if let captureDate {
            // An instant in UTC ("2026-10-29T13:03:12Z"), readable and free of time zone guesswork.
            object["captureDate"] = ISO8601DateFormatter().string(from: captureDate)
        }
        switch location {
        case let .place(place):
            // Decimal degrees, north and east positive, as the EXIF GPS block would read once signed.
            object["location"] = ["latitude": place.latitude, "longitude": place.longitude]
        case .removed:
            object["location"] = Self.noLocation
        case nil:
            break
        }
        if let recipeData {
            guard let recipe = try? JSONSerialization.jsonObject(with: recipeData) as? [String: Any] else {
                throw ReadError.malformed(URL(filePath: "/"))
            }
            object["recipe"] = recipe
        }
        if let snapshotData {
            guard let snapshots = try? JSONSerialization.jsonObject(with: snapshotData) as? [String: Any] else {
                throw ReadError.malformed(URL(filePath: "/"))
            }
            object["snapshots"] = snapshots
        }
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    /// How a sidecar says the photo has no location, whatever its file says.
    private static let noLocation = "none"

    /// A position spelled `{"latitude": …, "longitude": …}`, or `"none"`; nil for anything else, a
    /// position out of range or half of one included.
    private static func locationCorrection(_ value: Any?) -> LocationCorrection? {
        if let text = value as? String {
            return text == noLocation ? .removed : nil
        }
        return (value as? [String: Any]).flatMap(coordinate).map(LocationCorrection.place)
    }

    private static func coordinate(_ object: [String: Any]) -> GeoCoordinate? {
        guard let latitude = (object["latitude"] as? NSNumber)?.doubleValue, let longitude = (object["longitude"] as? NSNumber)?.doubleValue,
              abs(latitude) <= 90, abs(longitude) <= 180
        else { return nil }
        return GeoCoordinate(latitude: latitude, longitude: longitude)
    }

    /// Re-serializes a JSON object with sorted keys so equal recipes give equal bytes.
    private static func canonical(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }
}

nonisolated extension ItemFlag {
    /// Human-readable spelling used in sidecars, unlike the integer stored in the catalog.
    var sidecarName: String {
        switch self {
        case .picked: "pick"
        case .rejected: "reject"
        case .none: "none"
        }
    }

    init(sidecarName: String?) {
        switch sidecarName {
        case "pick": self = .picked
        case "reject": self = .rejected
        default: self = .none
        }
    }
}
