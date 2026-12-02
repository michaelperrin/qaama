import Foundation

/// Which keyword sits under which: the hierarchy of the keywords, kept by Qaama alone.
///
/// Only the vocabulary is kept here, never a photo's keywords. A photo holds its keyword and that
/// keyword's ancestors as plain keywords (`Tit`, `Birds`, `Animals`), which Photos and other apps
/// read as they are; the hierarchy is told from this tree. Photos has no hierarchy of its own, and
/// the same goes for folders, so both sources work the same way (decided on 02/12/2026, see
/// `docs/PLAN.md`). Names are compared as written.
public nonisolated struct KeywordTree: Codable, Hashable, Sendable {
    /// The keyword each keyword sits under, by name. A keyword that isn't here sits at the top.
    public private(set) var parents: [String: String]

    public init(parents: [String: String] = [:]) {
        self.parents = parents
    }

    public func parent(of keyword: String) -> String? {
        parents[keyword]
    }

    /// The keywords above `keyword`, its parent first. Stops at a loop, which `move` never makes
    /// but a file edited by hand could hold.
    public func ancestors(of keyword: String) -> [String] {
        var ancestors: [String] = []
        var seen: Set<String> = [keyword]
        var current = keyword
        while let parent = parents[current], seen.insert(parent).inserted {
            ancestors.append(parent)
            current = parent
        }
        return ancestors
    }

    /// Every keyword below `keyword`, at any depth.
    public func descendants(of keyword: String) -> Set<String> {
        var children: [String: [String]] = [:]
        for (child, parent) in parents {
            children[parent, default: []].append(child)
        }
        var found: Set<String> = []
        var pending = children[keyword] ?? []
        while let next = pending.popLast() {
            if next != keyword, found.insert(next).inserted {
                pending += children[next] ?? []
            }
        }
        return found
    }

    /// The keywords of `known` (those in use) and every keyword the tree names, each once, under
    /// its parent, sorted as the Finder sorts names at every level.
    public func outline(known: some Sequence<String>) -> [KeywordNode] {
        var names = Set(known)
        for (child, parent) in parents {
            names.insert(child)
            names.insert(parent)
        }
        var children: [String: [String]] = [:]
        var roots: [String] = []
        for name in names {
            // A keyword whose parents loop is shown at the top rather than nowhere.
            if let parent = parents[name], reachesTop(name) {
                children[parent, default: []].append(name)
            } else {
                roots.append(name)
            }
        }
        func nodes(_ names: [String]) -> [KeywordNode] {
            names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
                .map { KeywordNode(name: $0, children: nodes(children[$0] ?? [])) }
        }
        return nodes(roots)
    }

    /// The keyword after the keywords above it, the one at the top first: `Animals`, `Birds`, `Tit`.
    public func path(of keyword: String) -> [String] {
        ancestors(of: keyword).reversed() + [keyword]
    }

    /// The keywords of a photo that no other of its keywords sits under: what the panel shows, the
    /// others coming with them. A keyword given on its own above another one can't be told apart,
    /// and isn't shown either.
    public func leaves(of keywords: [String]) -> [String] {
        let above = Set(keywords.flatMap(ancestors(of:)))
        return keywords.filter { !above.contains($0) }
    }

    /// The keywords with every keyword above each of them, those added after the ones given: what a
    /// photo holds, as Photos and other apps read it.
    public func withAncestors(_ keywords: [String]) -> [String] {
        var result = keywords
        var seen = Set(keywords)
        for keyword in keywords {
            for ancestor in ancestors(of: keyword) where seen.insert(ancestor).inserted {
                result.append(ancestor)
            }
        }
        return result
    }

    /// The keywords of a photo once `keyword` moved from where `old` had it to where this tree has
    /// it. The keywords that were above it go, unless another keyword of the photo sits under them
    /// here; then every keyword gets the keywords above it here. A keyword above it that was given
    /// on its own can't be told from one that came with it: it goes too.
    public func keywords(_ keywords: [String], afterMoving keyword: String, from old: KeywordTree) -> [String] {
        let previousAncestors = Set(old.ancestors(of: keyword))
        return withAncestors(keywords.filter { !previousAncestors.contains($0) })
    }

    /// Whether going from parent to parent ends at a keyword at the top, rather than in a loop.
    private func reachesTop(_ keyword: String) -> Bool {
        var seen: Set<String> = [keyword]
        var current = keyword
        while let parent = parents[current] {
            guard seen.insert(parent).inserted else { return false }
            current = parent
        }
        return true
    }

    /// Puts `keyword` under `parent`, or at the top for nil. Refused (false) when it would put a
    /// keyword under itself or under one of its own descendants.
    @discardableResult
    public mutating func move(_ keyword: String, under parent: String?) -> Bool {
        guard let parent else {
            parents[keyword] = nil
            return true
        }
        guard parent != keyword, !descendants(of: keyword).contains(parent) else { return false }
        parents[keyword] = parent
        return true
    }
}

/// A keyword and the keywords under it, as the sidebar lists them.
public nonisolated struct KeywordNode: Identifiable, Hashable, Sendable {
    public var name: String
    public var children: [KeywordNode]

    public var id: String {
        name
    }

    public init(name: String, children: [KeywordNode] = []) {
        self.name = name
        self.children = children
    }
}
