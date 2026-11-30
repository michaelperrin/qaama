import Foundation
import LibraryKit
import OSLog

/// Export Unmodified Original: the files the photos were taken as, untouched, written into a folder
/// (`LibrarySource.writeOriginalFiles`: both files of a RAW + JPEG pair), whatever their edit.
/// Photos one at a time, with progress, Stop and the failures to show. A file never replaces one
/// already in the folder: it takes a number, the same for every file of a photo, so a pair keeps
/// one name.
@Observable
public final class OriginalExportModel {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "OriginalExportModel")

    public let assets: [LibraryAsset]
    private let source: any LibrarySource
    public private(set) var isRunning = false
    /// Photos handled so far, written or not.
    public private(set) var completedCount = 0
    public private(set) var writtenCount = 0
    public private(set) var failures: [ExportFailure] = []
    private var isCancelled = false

    public init(assets: [LibraryAsset], source: any LibrarySource) {
        self.assets = assets
        self.source = source
    }

    public var isFinished: Bool {
        !isRunning && completedCount > 0
    }

    /// Writes every photo's originals into `folder` (security-scoped when chosen by the user).
    public func run(to folder: URL) async {
        isRunning = true
        isCancelled = false
        completedCount = 0
        writtenCount = 0
        failures = []
        defer { isRunning = false }
        let accessing = folder.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                folder.stopAccessingSecurityScopedResource()
            }
        }
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("Original Export-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var taken = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path))?.map { $0.lowercased() } ?? [])
        let clock = ContinuousClock()
        let start = clock.now
        for asset in assets where !isCancelled {
            let directory = staging.appendingPathComponent(asset.id.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let files = try await source.writeOriginalFiles(of: asset, into: directory)
                let names = Self.uniqueNames(for: files.map(\.lastPathComponent), taken: &taken)
                try await Task.detached(priority: .userInitiated) {
                    for (file, name) in zip(files, names) {
                        try FileManager.default.moveItem(at: file, to: folder.appendingPathComponent(name))
                    }
                }.value
                writtenCount += 1
            } catch {
                let name = source.originalFileName(for: asset) ?? asset.id
                failures.append(ExportFailure(name: name, message: error.localizedDescription))
                Self.logger.error("Export of the original of \(name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            }
            completedCount += 1
        }
        Self.logger.notice("Exported the originals of \(self.writtenCount) of \(self.assets.count) photos in \(clock.now - start, privacy: .public)")
    }

    public func cancel() {
        isCancelled = true
    }

    /// The names of one photo's files, numbered alike when one of them is taken: `DSCF0001.RAF` and
    /// `DSCF0001.JPG` become `DSCF0001 2.RAF` and `DSCF0001 2.JPG`. Comparisons ignore case like the
    /// file system; the names chosen are added to `taken`.
    nonisolated static func uniqueNames(for names: [String], taken: inout Set<String>) -> [String] {
        var number = 1
        while true {
            let candidates = names.map { name in
                guard number > 1 else { return name }
                let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
                return ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)"
            }
            if !candidates.contains(where: { taken.contains($0.lowercased()) }) {
                taken.formUnion(candidates.map { $0.lowercased() })
                return candidates
            }
            number += 1
        }
    }
}
