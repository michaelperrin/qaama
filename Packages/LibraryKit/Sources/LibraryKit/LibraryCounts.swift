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
