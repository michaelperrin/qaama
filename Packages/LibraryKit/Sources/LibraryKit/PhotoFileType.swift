import Foundation
import UniformTypeIdentifiers

/// A kind of image file as the File Type filter offers it: the variants of one format are one
/// choice (JPG and JPEG, HEIC and HEIF), and every RAW format is one.
///
/// A photo is a RAW when its library says so (`isRAW`, which a folder tells from the type and
/// Photos from its RAW album), whatever its type: an asset of Photos that holds a RAW and a JPEG
/// together has the JPEG's type and is both. Any other image whose type is none of the formats
/// named is `other`.
public nonisolated enum PhotoFileType: String, CaseIterable, Codable, Hashable, Sendable {
    case raw
    case jpeg
    case heif
    case png
    case tiff
    case other

    /// The type identifiers of a format, as the catalog and the Photos index store them; none for
    /// `raw` and `other`, which are told otherwise.
    public var typeIdentifiers: [String] {
        switch self {
        case .raw, .other: []
        case .jpeg: [UTType.jpeg.identifier]
        case .heif: [UTType.heic.identifier, UTType.heif.identifier, "public.heics", "public.avci"]
        case .png: [UTType.png.identifier]
        case .tiff: [UTType.tiff.identifier]
        }
    }

    /// The kinds a file is, from its type and from whether its library holds it as a RAW.
    public static func kinds(of typeIdentifier: String, isRAW: Bool) -> Set<PhotoFileType> {
        var kinds: Set<PhotoFileType> = isRAW ? [.raw] : []
        if let named = named.first(where: { $0.typeIdentifiers.contains(typeIdentifier) }) {
            kinds.insert(named)
        } else if !isRAW {
            kinds.insert(.other)
        }
        return kinds
    }

    /// The formats told by their type identifiers.
    private static let named: [PhotoFileType] = allCases.filter { !$0.typeIdentifiers.isEmpty }

    /// A file of one of `kinds` as an SQL condition on a table with `isRAW` and `fileType`
    /// columns, under `table`'s name, with the values to bind. Nothing asked matches nothing.
    static func condition(_ kinds: Set<PhotoFileType>, table: String) -> (sql: String, arguments: [String]) {
        var parts: [String] = []
        var arguments: [String] = []
        if kinds.contains(.raw) {
            parts.append("\(table).isRAW = 1")
        }
        let identifiers = named.filter(kinds.contains).flatMap(\.typeIdentifiers)
        if !identifiers.isEmpty {
            parts.append("\(table).fileType IN (\(Array(repeating: "?", count: identifiers.count).joined(separator: ", ")))")
            arguments += identifiers
        }
        if kinds.contains(.other) {
            let known = named.flatMap(\.typeIdentifiers)
            parts.append("(\(table).isRAW = 0 AND \(table).fileType NOT IN (\(Array(repeating: "?", count: known.count).joined(separator: ", "))))")
            arguments += known
        }
        return parts.isEmpty ? ("0", []) : ("(" + parts.joined(separator: " OR ") + ")", arguments)
    }
}
