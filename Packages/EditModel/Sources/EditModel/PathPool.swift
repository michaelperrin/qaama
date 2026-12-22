import Foundation
import Synchronization

/// The paths of brush strokes and retouches written once for several recipes: a document that
/// holds many states of the same edit (a photo's history) would otherwise repeat every path in
/// every state, and a path is by far the heaviest thing a recipe holds.
///
/// Put in the `userInfo` of an encoder or a decoder under `CodingUserInfoKey.pathPool`: strokes and
/// retouches then write the number of their path in the pool in place of its points, and read it
/// back from there. The document writes the pool's `paths` after its recipes, and reads them first.
/// Without a pool a recipe is written whole, as a sidecar holds it.
public final class PathPool: Sendable {
    private struct Paths {
        var list: [[UnitPoint2D]] = []
        var numbers: [[UnitPoint2D]: Int] = [:]
    }

    private let paths = Mutex(Paths())

    public init(paths list: [[UnitPoint2D]] = []) {
        paths.withLock { $0.list = list }
    }

    /// Every path given a number so far, in that order.
    public var list: [[UnitPoint2D]] {
        paths.withLock { $0.list }
    }

    /// The paths a document holds, before its recipes are read.
    public func fill(with list: [[UnitPoint2D]]) {
        paths.withLock { $0 = Paths(list: list) }
    }

    func number(of path: [UnitPoint2D]) -> Int {
        paths.withLock { paths in
            if let number = paths.numbers[path] {
                return number
            }
            paths.list.append(path)
            paths.numbers[path] = paths.list.count - 1
            return paths.list.count - 1
        }
    }

    func path(numbered number: Int) -> [UnitPoint2D]? {
        paths.withLock { $0.list.indices.contains(number) ? $0.list[number] : nil }
    }
}

public extension CodingUserInfoKey {
    /// Where an encoder or a decoder holds the `PathPool` of the document it works on.
    static let pathPool = CodingUserInfoKey(rawValue: "fr.michaelperrin.qaama.pathPool")!
}

extension KeyedEncodingContainer {
    /// Writes a path: its number in the encoder's pool when it has one, its points otherwise.
    mutating func encode(path: [UnitPoint2D], forKey key: Key, of encoder: Encoder) throws {
        if let pool = encoder.userInfo[.pathPool] as? PathPool {
            try encode(pool.number(of: path), forKey: key)
        } else {
            try encode(path, forKey: key)
        }
    }
}

extension KeyedDecodingContainer {
    func decodePath(forKey key: Key, of decoder: Decoder) throws -> [UnitPoint2D] {
        guard let pool = decoder.userInfo[.pathPool] as? PathPool, let number = try? decode(Int.self, forKey: key) else {
            return try decode([UnitPoint2D].self, forKey: key)
        }
        guard let path = pool.path(numbered: number) else {
            throw DecodingError.dataCorruptedError(forKey: key, in: self, debugDescription: "No path numbered \(number) in the document's pool")
        }
        return path
    }
}
