import Foundation
import OSLog

/// A library whose photos' keywords can be rewritten whatever it lists: what putting a keyword under
/// another needs, since every photo given that keyword takes its new parents. Photos are named by
/// their identifiers in the library, and their keywords are read from where the library keeps them
/// (the catalog for a folder, Photos itself), not from a listing.
public protocol KeywordRewriting: AnyObject {
    /// Tells the library among the others, across an undo: a folder removed and added again is
    /// another library.
    var keywordLibraryID: String { get }
    /// The photos given one of `keywords` (whole keywords, without case or accents), with all their
    /// keywords, by identifier.
    func photosGiven(_ keywords: Set<String>) async throws -> [String: [String]]
    /// The keywords of these photos, by identifier; a photo gone is left out.
    func keywords(ofPhotos ids: [String]) async throws -> [String: [String]]
    /// Gives each photo these keywords, in place of its own. Returns the errors, by identifier.
    func writeKeywords(_ keywords: [String: [String]]) async -> [String: any Error]
}

/// Puts keywords under others, or back at the top, and rewrites the photos that hold them so each
/// holds its keywords' new parents and none of the old ones (see `KeywordTree.keywords(_:afterMoving:from:)`).
/// Every move is one undoable step, the tree and the photos together.
///
/// Changes run one after the other, undos and redos included (`UndoableSteps`). The organizer lives
/// as long as the app: a safe target for the windows' undo managers.
public final class KeywordOrganizer {
    private let store: KeywordTreeStore
    /// The libraries to rewrite: the Photos library and the folders of now.
    private let libraries: () -> [any KeywordRewriting]
    private lazy var steps = UndoableSteps<Step>(category: "KeywordOrganizer") { [weak self] step in
        try await self?.perform(step)
    }

    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "KeywordOrganizer")

    public init(store: KeywordTreeStore, libraries: @escaping () -> [any KeywordRewriting]) {
        self.store = store
        self.libraries = libraries
    }

    /// A change of the tree, with the keywords of the photos it rewrote.
    enum Step: Sendable {
        /// Puts a keyword under another, or at the top for nil, and rewrites the photos.
        case move(keyword: String, parent: String?)
        /// Puts a tree back, and these photos' keywords, by library and photo identifier.
        case restore(tree: KeywordTree, photos: [String: [String: [String]]])
    }

    /// Whether `keyword` can go under `parent` (nil: the top): not under itself or a keyword below
    /// it, nor where it already is. For the sidebar to accept a drop or not.
    public func canMove(_ keyword: String, under parent: String?) -> Bool {
        var tree = store.tree
        return tree.parent(of: keyword) != parent && tree.move(keyword, under: parent)
    }

    /// Puts `keyword` under `parent`, or at the top for nil, and rewrites the photos that hold it or
    /// a keyword below it. Undoing puts the tree and those photos back as they were. False when
    /// the move isn't one (`canMove`).
    @discardableResult
    public func move(_ keyword: String, under parent: String?, undoManager: UndoManager?) async throws -> Bool {
        guard canMove(keyword, under: parent) else { return false }
        let inverse = try await steps.run(.move(keyword: keyword, parent: parent))
        steps.register(inverse, named: "Move Keyword", with: undoManager)
        return inverse != nil
    }

    /// Files a keyword typed for the first time inside another, before photos are given it. The
    /// same step as a move, which finds no photo to rewrite, under another name in the Edit menu.
    @discardableResult
    public func add(_ keyword: String, under parent: String, undoManager: UndoManager?) async throws -> Bool {
        guard canMove(keyword, under: parent) else { return false }
        let inverse = try await steps.run(.move(keyword: keyword, parent: parent))
        steps.register(inverse, named: "New Keyword", with: undoManager)
        return inverse != nil
    }

    /// Waits for the changes in flight, undos and redos included; for tests.
    func waitUntilIdle() async {
        await steps.waitUntilIdle()
    }

    private func perform(_ step: Step) async throws -> Step? {
        switch step {
        case let .move(keyword, parent):
            let old = store.tree
            var new = old
            guard new.move(keyword, under: parent), new != old else { return nil }
            let affected = old.descendants(of: keyword).union([keyword])
            var rewrite = Rewrite()
            for library in libraries() {
                do {
                    let current = try await library.photosGiven(affected)
                    let wanted = current.compactMapValues { keywords -> [String]? in
                        let rewritten = new.keywords(keywords, afterMoving: keyword, from: old)
                        return rewritten == keywords ? nil : rewritten
                    }
                    await rewrite.write(wanted, to: library, previous: current)
                } catch {
                    rewrite.failed(error)
                }
            }
            try rewrite.check(logger)
            store.replace(with: new)
            logger.notice("Moved a keyword, rewriting \(rewrite.count) photos")
            return .restore(tree: old, photos: rewrite.before)
        case let .restore(tree, photos):
            let undone = store.tree
            var rewrite = Rewrite()
            for library in libraries() {
                guard let wanted = photos[library.keywordLibraryID], !wanted.isEmpty else { continue }
                do {
                    let current = try await library.keywords(ofPhotos: Array(wanted.keys))
                    await rewrite.write(wanted.filter { current[$0.key] != nil }, to: library, previous: current)
                } catch {
                    rewrite.failed(error)
                }
            }
            try rewrite.check(logger)
            store.replace(with: tree)
            return .restore(tree: undone, photos: rewrite.before)
        }
    }

    /// The photos of one step rewritten so far, with the keywords they had before, by library, and
    /// the first error met.
    private struct Rewrite {
        var before: [String: [String: [String]]] = [:]
        var count = 0
        var failures = 0
        var error: (any Error)?

        /// Writes the keywords. The photos that fail are logged and left out of the undo.
        mutating func write(_ wanted: [String: [String]], to library: any KeywordRewriting, previous: [String: [String]]) async {
            guard !wanted.isEmpty else { return }
            let errors = await library.writeKeywords(wanted)
            if let first = errors.values.first {
                failed(first, count: errors.count)
            }
            let written = previous.filter { wanted[$0.key] != nil && errors[$0.key] == nil }
            before[library.keywordLibraryID] = written
            count += written.count
        }

        mutating func failed(_ error: any Error, count: Int = 1) {
            self.error = self.error ?? error
            failures += count
        }

        /// Throws when photos were to be rewritten and none was: the tree then stays as it was, and
        /// nothing is registered to undo. Some failing among others is only logged: the step goes on
        /// with the photos rewritten.
        func check(_ logger: Logger) throws {
            guard let error else { return }
            logger.error("Couldn't rewrite the keywords of \(failures) photos: \(error.localizedDescription, privacy: .public)")
            if count == 0 {
                throw error
            }
        }
    }
}
