import Foundation

/// What the name of a keyword typed in Qaama may hold. The separator is kept for a hierarchy of
/// keywords, wished for later: a path such as `Animals|Birds|Tit`, as Lightroom writes in
/// `lr:hierarchicalSubject`. No keyword made in Qaama holds it, so a name is never mistaken for a
/// path. Keywords that already hold it, read from Photos or from a file, are left as they are:
/// changing them would write to photos nobody asked to change.
public nonisolated enum KeywordName {
    /// Between a keyword and the one it sits under, in a path.
    public static let hierarchySeparator: Character = "|"

    /// The name without the separator, trimmed; nil when nothing is left.
    public static func cleaned(_ name: String) -> String? {
        let cleaned = name.filter { $0 != hierarchySeparator }.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// The keywords given to a photo: those it already had are kept as they are, the others are cleaned.
    public static func typed(_ keywords: [String], keeping existing: [String]) -> [String] {
        let existing = Set(existing)
        return keywords.compactMap { existing.contains($0) ? $0 : cleaned($0) }
    }
}
