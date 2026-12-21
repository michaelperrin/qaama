import Foundation
import GRDB
import ImageIOKit

/// A folder the user added to the library, as stored in the catalog.
public nonisolated struct CatalogFolder: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// Security-scoped bookmark, the only way back to the folder in the sandbox.
    public var bookmark: Data
    public var displayName: String
    public var lastScan: Date?

    public init(id: UUID = UUID(), bookmark: Data, displayName: String, lastScan: Date? = nil) {
        self.id = id
        self.bookmark = bookmark
        self.displayName = displayName
        self.lastScan = lastScan
    }
}

/// Pick / reject decision on a photo.
public nonisolated enum ItemFlag: Int, Codable, Sendable {
    case rejected = -1
    case none = 0
    case picked = 1
}

/// An image file known to the catalog. The `id` is Qaama's own stable identifier; everything
/// else can change when the file is renamed, moved or re-edited.
public nonisolated struct CatalogItem: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var folderID: UUID
    /// Path from the folder root, e.g. `Trip/DSCF0001.RAF`.
    public var relativePath: String
    public var fileName: String {
        didSet { foldedName = SearchText.fold(fileName) }
    }

    /// Uniform type identifier, e.g. `com.fuji.raw-image`.
    public var fileType: String
    public var fileSize: Int64
    public var contentModified: Date
    /// `URLResourceKey.fileResourceIdentifierKey`, serialized; survives renames on the same volume.
    public var fileIdentifier: Data?
    /// Size, date and partial hash; computed on demand to recognize copies on other volumes.
    public var fingerprint: String?
    public var isMissing: Bool
    public var missingSince: Date?

    // Image metadata, nil until the second scan phase reads the header.
    public var pixelWidth: Int?
    public var pixelHeight: Int?
    public var orientation: Int?
    public var captureDate: Date?
    public var cameraMake: String?
    public var cameraModel: String?
    public var lens: String?
    public var iso: Int?
    public var exposureTime: Double?
    public var aperture: Double?
    public var focalLength: Double?
    /// Where the photo was taken, in degrees; both nil when the header holds no position.
    public var latitude: Double?
    public var longitude: Double?
    public var isRAW: Bool
    /// True for a video file: listed with the photos, played, never edited.
    public var isVideo = false
    /// How long a video plays, in seconds; nil for a photo, and until the metadata phase has read it.
    public var duration: Double?
    public var metadataRead: Date?

    // User decisions, mirrored from the sidecar.
    public var isFavorite = false
    public var rating: Int
    public var flag: ItemFlag
    public var keywords: [String] {
        didSet { foldedKeywords = SearchText.foldedList(keywords) }
    }

    public var hasEdit: Bool
    /// The sidecar's `recipeDigest`. The preview of the edit is cached under it rather than under the
    /// sidecar's date, which a rating or a flag moves too.
    public var recipeDigest: String?
    /// The capture date the user corrected; `captureDate` stays what the header says.
    public var captureDateOverride: Date?
    /// Where the user said the photo was taken, mirrored from the sidecar; `latitude` and `longitude`
    /// stay what the header says. Both nil when there is no correction.
    public var latitudeOverride: Double?
    public var longitudeOverride: Double?
    /// True when the user said the photo has no location, whatever the header says.
    public var locationRemoved = false
    public var sidecarModified: Date?

    public var pairedItemID: UUID?

    /// `fileName` and `keywords` as search compares them (`SearchText`), stored so the catalog only has
    /// to look for a substring. Kept in step by the observers above.
    public private(set) var foldedName: String
    public private(set) var foldedKeywords: String

    public init(id: UUID = UUID(), folderID: UUID, relativePath: String, fileType: String, fileSize: Int64,
                contentModified: Date, fileIdentifier: Data? = nil, isRAW: Bool = false)
    {
        self.id = id
        self.folderID = folderID
        self.relativePath = relativePath
        fileName = (relativePath as NSString).lastPathComponent
        foldedName = SearchText.fold(fileName)
        foldedKeywords = ""
        self.fileType = fileType
        self.fileSize = fileSize
        self.contentModified = contentModified
        self.fileIdentifier = fileIdentifier
        fingerprint = nil
        isMissing = false
        missingSince = nil
        self.isRAW = isRAW
        rating = 0
        flag = .none
        keywords = []
        hasEdit = false
    }

    /// When the photo was taken as far as the library is concerned: the user's correction, else the header's date.
    public var effectiveCaptureDate: Date? {
        captureDateOverride ?? captureDate
    }

    /// Where the header says the photo was taken.
    public var location: GeoCoordinate? {
        get {
            guard let latitude, let longitude else { return nil }
            return GeoCoordinate(latitude: latitude, longitude: longitude)
        }
        set {
            latitude = newValue?.latitude
            longitude = newValue?.longitude
        }
    }

    /// What the user said of where the photo was taken, if they said anything.
    public var locationCorrection: LocationCorrection? {
        get {
            if locationRemoved {
                return .removed
            }
            guard let latitudeOverride, let longitudeOverride else { return nil }
            return .place(GeoCoordinate(latitude: latitudeOverride, longitude: longitudeOverride))
        }
        set {
            locationRemoved = newValue == .removed
            latitudeOverride = newValue?.location?.latitude
            longitudeOverride = newValue?.location?.longitude
        }
    }

    /// Where the photo was taken as far as the library is concerned: the user's correction, else the header's.
    public var effectiveLocation: GeoCoordinate? {
        locationCorrection.map(\.location) ?? location
    }

    /// True when the header must be (re)read: never read, or the file changed since.
    public var needsMetadata: Bool {
        guard let metadataRead else { return true }
        return metadataRead < contentModified
    }
}

// MARK: - GRDB mapping

nonisolated extension CatalogFolder: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "folder"
}

nonisolated extension CatalogItem: FetchableRecord, PersistableRecord {
    public static let databaseTableName = "item"

    nonisolated enum Col {
        static let id = Column(CodingKeys.id)
        static let folderID = Column(CodingKeys.folderID)
        static let relativePath = Column(CodingKeys.relativePath)
        static let fileIdentifier = Column(CodingKeys.fileIdentifier)
        static let fingerprint = Column(CodingKeys.fingerprint)
        static let isMissing = Column(CodingKeys.isMissing)
        static let captureDate = Column(CodingKeys.captureDate)
        static let contentModified = Column(CodingKeys.contentModified)
        static let metadataRead = Column(CodingKeys.metadataRead)
        static let rating = Column(CodingKeys.rating)
        static let flag = Column(CodingKeys.flag)
    }

    // Each writer of an item updates only the columns it owns, so that one working from a row read
    // a while ago (a scan, a batch of headers) never puts back what another wrote meanwhile.

    /// What the listing phase knows of the file (`FolderIndexer`).
    static let fileColumns: [String] = [
        CodingKeys.relativePath, .fileName, .foldedName, .fileType, .fileSize, .contentModified, .fileIdentifier, .isRAW, .isVideo, .pairedItemID,
    ].map(\.stringValue)

    /// Where the file is, which a move made in Qaama changes (`CatalogStore.relocate(inFolder:paths:)`).
    static let pathColumns: [String] = [CodingKeys.relativePath, .fileName, .foldedName].map(\.stringValue)

    /// What the metadata phase reads in the file (`MetadataIndexer`).
    static let headerColumns: [String] = [
        CodingKeys.pixelWidth, .pixelHeight, .orientation, .captureDate, .cameraMake, .cameraModel, .lens, .iso, .exposureTime,
        .aperture, .focalLength, .latitude, .longitude, .duration, .fingerprint, .metadataRead,
    ].map(\.stringValue)

    /// What the sidecar says (`CatalogItem.apply(_:modified:)`, and the source when it writes one).
    static let decisionColumns: [String] = [
        CodingKeys.isFavorite, .rating, .flag, .keywords, .foldedKeywords, .hasEdit, .recipeDigest, .captureDateOverride, .latitudeOverride, .longitudeOverride,
        .locationRemoved, .sidecarModified,
    ].map(\.stringValue)
}
