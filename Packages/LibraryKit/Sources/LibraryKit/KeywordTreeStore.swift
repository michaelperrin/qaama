import Foundation
import Observation
import OSLog

/// Keeps the hierarchy of the keywords (`KeywordTree`) in a JSON file of Application Support: user
/// data, which the catalog can't rebuild, as the filter presets are.
@Observable
public final class KeywordTreeStore {
    public private(set) var tree = KeywordTree()
    public private(set) var isLoaded = false

    @ObservationIgnored private let fileURL: URL?
    /// The write under way: the next one waits for it, so the file ends as the last change left it.
    @ObservationIgnored private var writing: Task<Void, Never>?
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "KeywordTreeStore")

    /// `fileURL` is where the tree is kept; nil keeps it in memory (previews, tests).
    public init(fileURL: URL? = nil, tree: KeywordTree = KeywordTree()) {
        self.fileURL = fileURL
        self.tree = tree
    }

    public static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("KeywordTree.json")
    }

    /// Reads the tree saved before. Calling it again is a no-op.
    public func load() async {
        guard !isLoaded else { return }
        isLoaded = true
        guard let fileURL else { return }
        let read = await Task.detached { () -> Result<KeywordTree?, Error> in
            guard FileManager.default.fileExists(atPath: fileURL.path(percentEncoded: false)) else { return .success(nil) }
            return Result { try JSONDecoder().decode(KeywordTree.self, from: Data(contentsOf: fileURL)) }
        }.value
        switch read {
        case let .success(saved):
            if let saved {
                tree = saved
                logger.notice("Loaded the hierarchy of \(saved.parents.count) keywords")
            }
        case let .failure(error):
            logger.error("Couldn't read the keyword hierarchy: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Replaces the tree and saves it.
    func replace(with changed: KeywordTree) {
        guard changed != tree else { return }
        tree = changed
        write()
    }

    /// Waits for the file to hold the last change, for tests.
    func settled() async {
        await writing?.value
    }

    private func write() {
        guard let fileURL else { return }
        let tree = tree
        let logger = logger
        writing = Task.detached { [writing] in
            await writing?.value
            do {
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                try encoder.encode(tree).write(to: fileURL, options: .atomic)
            } catch {
                logger.error("Couldn't save the keyword hierarchy: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
