import EditModel
import Foundation

/// JSON holding several states of a photo's edit: the entries, and the paths of their brush strokes
/// and retouches, each written once (`PathPool`). Every entry holds a whole recipe, which repeats
/// the one before with every path painted so far: measured on 200 brush strokes, 136 MB of JSON
/// without the pool.
nonisolated struct PathPooledDocument<Entry: Codable>: Codable {
    private var entries: [Entry]

    private enum CodingKeys: String, CodingKey {
        case entries, paths
    }

    private init(entries: [Entry]) {
        self.entries = entries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The paths first: the entries read theirs from the pool.
        try (decoder.userInfo[.pathPool] as? PathPool)?.fill(with: container.decode([[UnitPoint2D]].self, forKey: .paths))
        entries = try container.decode([Entry].self, forKey: .entries)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        // The entries first: writing them is what fills the pool.
        try container.encode(entries, forKey: .entries)
        try container.encode((encoder.userInfo[.pathPool] as? PathPool)?.list ?? [], forKey: .paths)
    }

    static func data(for entries: [Entry], dates: JSONEncoder.DateEncodingStrategy = .deferredToDate) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = dates
        encoder.userInfo[.pathPool] = PathPool()
        return try encoder.encode(Self(entries: entries))
    }

    static func entries(from data: Data, dates: JSONDecoder.DateDecodingStrategy = .deferredToDate) throws -> [Entry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = dates
        decoder.userInfo[.pathPool] = PathPool()
        return try decoder.decode(Self.self, from: data).entries
    }
}
