import Foundation

/// How many photos and videos a listing holds, as a window's subtitle tells it: "1204 photos ·
/// 37 videos", a kind without any left out, and "matching" for a listing a filter narrowed.
public nonisolated enum LibraryCounts {
    public static func text(photos: Int, videos: Int, matching: Bool = false) -> String {
        let kind = matching ? "matching " : ""
        var parts: [String] = []
        if photos > 0 || videos <= 0 {
            parts.append("\(max(photos, 0)) \(kind)\(photos == 1 ? "photo" : "photos")")
        }
        if videos > 0 {
            parts.append("\(videos) \(kind)\(videos == 1 ? "video" : "videos")")
        }
        return parts.joined(separator: " · ")
    }
}

/// How long a video plays, as a clock shows it: 0:07, 1:23, 1:02:03.
public nonisolated enum VideoDuration {
    public static func text(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded()), 0)
        let hours = total / 3600, minutes = total % 3600 / 60, rest = total % 60
        let tail = String(format: "%02d", rest)
        return hours > 0 ? "\(hours):\(String(format: "%02d", minutes)):\(tail)" : "\(minutes):\(tail)"
    }
}

/// What a command or a question calls what it acts on: photos, videos, or items when it acts on
/// both ("Delete Video", "Delete 3 Items", "Delete this video?").
public nonisolated enum MediaNoun: Hashable, Sendable {
    case photo
    case video
    case item

    /// Photos unless every one is a video; items for a mix. Nothing is photos, as a library without videos.
    public init(_ assets: some Sequence<LibraryAsset>) {
        var photos = false, videos = false
        for asset in assets {
            if asset.isVideo {
                videos = true
            } else {
                photos = true
            }
            if photos, videos {
                break
            }
        }
        self = videos ? (photos ? .item : .video) : .photo
    }

    /// As a menu item writes it: "Photo", "Videos".
    public func title(count: Int) -> String {
        switch self {
        case .photo: count == 1 ? "Photo" : "Photos"
        case .video: count == 1 ? "Video" : "Videos"
        case .item: count == 1 ? "Item" : "Items"
        }
    }

    /// As a sentence writes it: "photo", "videos".
    public func text(count: Int) -> String {
        title(count: count).lowercased()
    }

    /// A menu item on that many of them: "Delete Video", "Delete 3 Items".
    public func command(_ verb: String, count: Int) -> String {
        count > 1 ? "\(verb) \(count) \(title(count: count))" : "\(verb) \(title(count: 1))"
    }
}

public extension LibrarySource {
    /// What these photos of the listing are, for the commands that name them. Where the listing
    /// holds no video there is nothing to look up; a selection too large to look up at every
    /// update of a menu (more than `MediaNoun.lookupLimit`) is items.
    func noun(of ids: Set<LibraryAsset.ID>) -> MediaNoun {
        guard videoCount > 0 else { return .photo }
        guard videoCount < assets.count else { return .video }
        guard ids.count <= MediaNoun.lookupLimit else { return .item }
        return MediaNoun(ids.compactMap { asset(id: $0) })
    }
}

public extension MediaNoun {
    /// How many photos a menu looks up to name them.
    static let lookupLimit = 200
}
