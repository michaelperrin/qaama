import Foundation
import ImageIOKit

/// One value written about a photo: a decision (favorite, rating, flag, keywords) or a correction of what it
/// says about itself (capture date, location). Sources write many at once (`LibrarySource.write(_:)`),
/// which a command on a large selection needs: Photos costs one transaction per write and a folder
/// one catalog write, whatever the number of photos they hold.
public nonisolated enum AssetChange: Hashable, Sendable {
    case favorite(Bool)
    case rating(Int)
    case flag(ItemFlag)
    case keywords([String])
    /// Nil goes back to the date of the file, where the source keeps one.
    case captureDate(Date?)
    /// Nil says the photo has no location.
    case location(GeoCoordinate?)
}

/// A change and the photo it is for.
public nonisolated struct AssetChangeRequest: Hashable, Sendable {
    public var asset: LibraryAsset
    public var change: AssetChange

    public init(asset: LibraryAsset, change: AssetChange) {
        self.asset = asset
        self.change = change
    }
}

public extension LibrarySource {
    /// Writes one change through the setter of its kind. What `write(_:)` does by default, one photo
    /// after the other, for a source that has nothing to gain from writing many at once.
    func writeOne(_ change: AssetChange, to asset: LibraryAsset) async throws {
        switch change {
        case let .favorite(isFavorite): try await setFavorite(isFavorite, for: asset)
        case let .rating(rating): try await setRating(rating, for: asset)
        case let .flag(flag): try await setFlag(flag, for: asset)
        case let .keywords(keywords): try await setKeywords(keywords, for: asset)
        case let .captureDate(date): try await setCaptureDate(date, for: asset)
        case let .location(location): try await setLocation(location, for: asset)
        }
    }

    /// Writes one change through `write(_:)`, throwing its error: the setters of a source that writes
    /// in batches are made of it, so one photo and many take the same path.
    func writeBatched(_ change: AssetChange, to asset: LibraryAsset) async throws {
        if let error = await write([AssetChangeRequest(asset: asset, change: change)])[0] {
            throw error
        }
    }
}
