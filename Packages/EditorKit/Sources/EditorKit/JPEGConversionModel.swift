import Foundation
import LibraryKit
import OSLog
import RenderEngine

/// Convert to JPEG, and Keep Only JPEG for pairs: RAW photos replaced by JPEGs of what they show, the RAW files going where the
/// library puts deleted photos (`LibrarySource.convertToJPEG`).
///
/// A RAW without an edit whose camera shot a JPEG with it keeps that one, as it is. The others are
/// rendered with their edit at full size, one at a time, into a temporary folder; the library is
/// only changed once all of them are, in one undoable step, so stopping meanwhile changes nothing.
@Observable
public final class JPEGConversionModel {
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "JPEGConversionModel")

    /// The RAW photos among those asked for.
    public let assets: [LibraryAsset]
    private let source: any LibrarySource
    /// The command run: the name of the undo.
    public let command: RAWFileCommand
    /// Photos rendered so far, or found not to need it.
    public private(set) var completedCount = 0
    /// True once the photos are being replaced: too late to stop.
    public private(set) var isReplacing = false
    public private(set) var isFinished = false
    public private(set) var failures: [ExportFailure] = []
    /// The photos replaced, by identifier.
    public private(set) var convertedIDs: [LibraryAsset.ID] = []
    private var isCancelled = false

    public init(assets: [LibraryAsset], source: any LibrarySource, command: RAWFileCommand = .convertToJPEG) {
        self.assets = RAWFileChoice.rawPhotos(of: assets)
        self.command = command
        self.source = source
    }

    public func run(undoManager: UndoManager?) async {
        let clock = ContinuousClock()
        let start = clock.now
        let staging = FileManager.default.temporaryDirectory.appendingPathComponent("JPEG Conversion-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: staging)
            isFinished = true
        }
        var conversions: [JPEGConversion] = []
        for asset in assets {
            guard !isCancelled else { return }
            do {
                try await conversions.append(conversion(of: asset, staging: staging))
            } catch {
                fail(asset, error)
            }
            completedCount += 1
        }
        guard !isCancelled, !conversions.isEmpty else { return }
        isReplacing = true
        do {
            let failed = try await source.convertToJPEG(conversions, named: command.title, undoManager: undoManager)
            for conversion in conversions {
                if let error = failed[conversion.asset.id] {
                    fail(conversion.asset, error)
                } else {
                    convertedIDs.append(conversion.asset.id)
                }
            }
        } catch {
            for conversion in conversions {
                fail(conversion.asset, error)
            }
        }
        Self.logger.notice("Converted \(self.convertedIDs.count) of \(self.assets.count) RAW photos to JPEG in \(clock.now - start, privacy: .public)")
    }

    /// Stops before anything is replaced; without effect after.
    public func cancel() {
        isCancelled = true
    }

    private func conversion(of asset: LibraryAsset, staging: URL) async throws -> JPEGConversion {
        if !asset.hasEdit, await source.hasCameraJPEG(for: asset) {
            return JPEGConversion(asset: asset, rendered: nil)
        }
        // No credits: they are for what leaves the library.
        // In a folder of its own: writing the next one clears its folder of files more than an hour old.
        let folder = staging.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = try await OutgoingPhotoFile.write(ExportItem.make(for: asset, in: source), into: folder, credits: ExportCredits())
        return JPEGConversion(asset: asset, rendered: file)
    }

    private func fail(_ asset: LibraryAsset, _ error: any Error) {
        let name = source.originalFileName(for: asset) ?? asset.id
        failures.append(ExportFailure(name: name, message: error.localizedDescription))
        Self.logger.error("Converting \(name, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
    }
}
