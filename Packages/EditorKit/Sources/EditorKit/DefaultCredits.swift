import Foundation
import RenderEngine

/// The author and copyright set in Settings, kept in the user defaults: written into every photo
/// that leaves Qaama rendered (exported, dragged or shared), where the export window doesn't set
/// its own. The Settings window edits the same keys with `@AppStorage`.
public nonisolated enum DefaultCredits {
    public static let authorKey = "defaultAuthor"
    public static let copyrightKey = "defaultCopyright"

    public static func read(from defaults: UserDefaults = .standard) -> ExportCredits {
        ExportCredits(author: defaults.string(forKey: authorKey) ?? "", copyright: defaults.string(forKey: copyrightKey) ?? "")
    }
}
