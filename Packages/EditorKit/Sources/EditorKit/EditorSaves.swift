import Foundation
import OSLog

/// Every editor model alive, so that the app can write their last changes before it quits: a
/// change waits a moment before it is saved (`EditorModel.autosaveDelay`), and a photo of the
/// Photos library takes a full render to save.
///
/// Models are held weakly. A model is alive while its editor shows it, and a closed one for as long
/// as its last save runs (that task holds it), which is exactly what quitting must wait for.
public final class EditorSaves {
    /// The app's, which every model joins unless given another (tests).
    public static let shared = EditorSaves()

    private let models = NSHashTable<EditorModel>.weakObjects()
    private let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "EditorSaves")

    public init() {}

    func register(_ model: EditorModel) {
        models.add(model)
    }

    /// True while some photo has a change that isn't written yet.
    public var hasPending: Bool {
        models.allObjects.contains(where: \.needsSaving)
    }

    /// Writes every change not written yet, now, and returns once they are all written or failed.
    public func saveAll() async {
        let pending = models.allObjects.filter(\.needsSaving)
        guard !pending.isEmpty else { return }
        let start = ContinuousClock.now
        await withTaskGroup { group in
            for model in pending {
                group.addTask { await model.saveChanges() }
            }
        }
        logger.notice("Saved the edits of \(pending.count) photos in \((ContinuousClock.now - start).formatted(.units(allowed: [.milliseconds])), privacy: .public)")
    }
}
