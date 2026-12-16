import EditModel
import Foundation
import Observation
import OSLog

/// A saved set of adjustments the user can apply to other photos.
public struct Preset: Identifiable, Hashable, Sendable {
    /// The folder and the name: two folders may each hold a preset of the same name.
    public var id: String {
        folder.map { "\($0)/\(name)" } ?? name
    }

    public let name: String
    /// The folder holding the preset, nil at the top level.
    public let folder: String?
    public let adjustments: AdjustmentSet

    public init(name: String, folder: String? = nil, adjustments: AdjustmentSet) {
        self.name = name
        self.folder = folder
        self.adjustments = adjustments
    }
}

/// Presets as JSON files, one per preset, in the app's Application Support folder, and their
/// folders as its subfolders, one level deep. File and folder names are the presets' and the
/// folders' names, so the folder is readable, and files can be shared and sorted by hand.
///
/// Every change but saving takes the window's undo manager: the inverse of each is known before it
/// is made (the preset deleted, the folder's presets), and undoing it registers its own inverse
/// under the same name, so Redo reads as the change did.
@Observable
public final class PresetStore {
    /// Every preset, those of the folders included: the top level's first, then each folder's, by name.
    public private(set) var presets: [Preset] = []
    /// The folders' names, sorted, empty ones included.
    public private(set) var folders: [String] = []

    private let directory: URL
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "PresetStore")
    /// The name a new folder takes until the user gives it one, as the Finder's.
    public static let untitledFolderName = "untitled folder"

    public static func defaultDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Presets", isDirectory: true)
    }

    public init(directory: URL = PresetStore.defaultDirectory()) {
        self.directory = directory
        reload()
    }

    /// The presets of one folder, or of the top level for nil.
    public func presets(in folder: String?) -> [Preset] {
        presets.filter { $0.folder == folder }
    }

    /// Reads every `.json` file of the folder and of its subfolders (not deeper); unreadable ones
    /// are skipped and logged.
    public func reload() {
        let entries = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey],
                                                                    options: .skipsHiddenFiles)) ?? []
        folders = entries
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .map(\.lastPathComponent)
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        presets = ([nil] + folders.map(Optional.some)).flatMap { folder in
            JSONFileFolder.load(AdjustmentSet.self, in: url(of: folder)).map { Preset(name: $0.name, folder: folder, adjustments: $0.value) }
        }
    }

    /// Saves (or replaces) a preset, at the top level or in a folder. Slashes and colons can't be
    /// in a file name; they're replaced.
    public func save(_ adjustments: AdjustmentSet, named rawName: String, in folder: String? = nil) throws {
        do {
            try JSONFileFolder.save(adjustments, named: rawName, in: url(of: folder))
        } catch JSONFileFolder.FolderError.emptyName {
            throw PresetError.emptyName
        }
        reload()
    }

    public func delete(_ preset: Preset, undoManager: UndoManager? = nil) throws {
        try remove(preset, actionName: "Delete Preset", undoManager: undoManager)
    }

    /// Renames a preset and returns it as renamed.
    @discardableResult
    public func rename(_ preset: Preset, to rawName: String, undoManager: UndoManager? = nil) throws -> Preset {
        let name = JSONFileFolder.fileSafe(rawName)
        guard !name.isEmpty else { throw PresetError.emptyName }
        let renamed = Preset(name: name, folder: preset.folder, adjustments: preset.adjustments)
        guard name != preset.name else { return renamed }
        try relocate(preset, to: renamed, actionName: "Rename Preset", undoManager: undoManager)
        return renamed
    }

    /// Moves a preset into a folder, or to the top level for nil.
    public func move(_ preset: Preset, to folder: String?, undoManager: UndoManager? = nil) throws {
        guard folder != preset.folder else { return }
        try relocate(preset, to: Preset(name: preset.name, folder: folder, adjustments: preset.adjustments),
                     actionName: "Move Preset", undoManager: undoManager)
    }

    /// Makes an empty folder and returns its name; without a name, the first free one of
    /// "untitled folder", "untitled folder 2"….
    @discardableResult
    public func createFolder(named rawName: String? = nil, undoManager: UndoManager? = nil) throws -> String {
        let name = try rawName.map(Self.folderName) ?? freeFolderName()
        guard !exists(url(of: name)) else { throw PresetError.folderTaken(name) }
        try place(folder: name, holding: [], actionName: "New Folder", undoManager: undoManager)
        return name
    }

    /// Renames a folder and returns its new name.
    @discardableResult
    public func renameFolder(_ folder: String, to rawName: String, undoManager: UndoManager? = nil) throws -> String {
        let name = try Self.folderName(rawName)
        guard name != folder else { return name }
        let isSameFolder = name.caseInsensitiveCompare(folder) == .orderedSame
        guard isSameFolder || !exists(url(of: name)) else { throw PresetError.folderTaken(name) }
        try moveFolder(folder, to: name, actionName: "Rename Folder", undoManager: undoManager)
        return name
    }

    /// Deletes a folder and the presets it holds.
    public func deleteFolder(_ folder: String, undoManager: UndoManager? = nil) throws {
        try remove(folder: folder, actionName: "Delete Folder", undoManager: undoManager)
    }

    // MARK: - Changes and their inverses

    /// Writes a preset in its folder; undoing removes it.
    private func place(_ preset: Preset, actionName: String, undoManager: UndoManager?) throws {
        try JSONFileFolder.save(preset.adjustments, named: preset.name, in: url(of: preset.folder))
        reload()
        registerUndo(undoManager, named: actionName) { try $0.remove(preset, actionName: actionName, undoManager: undoManager) }
    }

    /// Removes a preset's file; undoing writes it again.
    private func remove(_ preset: Preset, actionName: String, undoManager: UndoManager?) throws {
        try JSONFileFolder.delete(named: preset.name, in: url(of: preset.folder))
        reload()
        registerUndo(undoManager, named: actionName) { try $0.place(preset, actionName: actionName, undoManager: undoManager) }
    }

    /// Renames or moves a preset's file, refusing to replace another preset.
    private func relocate(_ preset: Preset, to target: Preset, actionName: String, undoManager: UndoManager?) throws {
        let source = JSONFileFolder.url(for: preset.name, in: url(of: preset.folder))
        let destination = JSONFileFolder.url(for: target.name, in: url(of: target.folder))
        // On a disk that ignores case, a new case for the same name finds the file itself there.
        let isSameFile = preset.folder == target.folder && preset.name.caseInsensitiveCompare(target.name) == .orderedSame
        guard isSameFile || !exists(destination) else { throw PresetError.nameTaken(target.name, folder: target.folder) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: source, to: destination)
        reload()
        registerUndo(undoManager, named: actionName) { try $0.relocate(target, to: preset, actionName: actionName, undoManager: undoManager) }
    }

    /// Makes a folder with presets in it (none for a new one); undoing removes it.
    private func place(folder: String, holding presets: [Preset], actionName: String, undoManager: UndoManager?) throws {
        let folderURL = url(of: folder)
        try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
        for preset in presets {
            try JSONFileFolder.save(preset.adjustments, named: preset.name, in: folderURL)
        }
        reload()
        registerUndo(undoManager, named: actionName) { try $0.remove(folder: folder, actionName: actionName, undoManager: undoManager) }
    }

    /// Removes a folder and its presets; undoing makes it again with them.
    private func remove(folder: String, actionName: String, undoManager: UndoManager?) throws {
        let held = presets(in: folder)
        try FileManager.default.removeItem(at: url(of: folder))
        reload()
        registerUndo(undoManager, named: actionName) {
            try $0.place(folder: folder, holding: held, actionName: actionName, undoManager: undoManager)
        }
    }

    private func moveFolder(_ folder: String, to name: String, actionName: String, undoManager: UndoManager?) throws {
        try FileManager.default.moveItem(at: url(of: folder), to: url(of: name))
        reload()
        registerUndo(undoManager, named: actionName) { try $0.moveFolder(name, to: folder, actionName: actionName, undoManager: undoManager) }
    }

    private func registerUndo(_ undoManager: UndoManager?, named actionName: String,
                              _ inverse: @escaping @MainActor @Sendable (PresetStore) throws -> Void)
    {
        guard let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { store in
            MainActor.assumeIsolated {
                do {
                    try inverse(store)
                } catch {
                    Self.logger.error("Couldn't undo \(actionName, privacy: .public): \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        undoManager.setActionName(actionName)
    }

    // MARK: - Names

    private func url(of folder: String?) -> URL {
        folder.map { directory.appendingPathComponent($0, isDirectory: true) } ?? directory
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    private func freeFolderName() -> String {
        let base = Self.untitledFolderName
        return ([base] + (2 ... 999).map { "\(base) \($0)" }).first { !exists(url(of: $0)) } ?? "\(base) \(UUID().uuidString)"
    }

    /// A folder name as a file name can hold it; a leading dot would hide the folder.
    private static func folderName(_ rawName: String) throws -> String {
        let name = JSONFileFolder.fileSafe(rawName)
        guard !name.isEmpty else { throw PresetError.emptyFolderName }
        guard !name.hasPrefix(".") else { throw PresetError.hiddenFolderName }
        return name
    }

    public enum PresetError: Error, LocalizedError, Equatable {
        case emptyName
        case emptyFolderName
        case hiddenFolderName
        case nameTaken(String, folder: String?)
        case folderTaken(String)

        public var errorDescription: String? {
            switch self {
            case .emptyName: "A preset needs a name."
            case .emptyFolderName: "A folder needs a name."
            case .hiddenFolderName: "A folder name can't begin with a period."
            case let .nameTaken(name, folder?): "The folder “\(folder)” already holds a preset named “\(name)”."
            case let .nameTaken(name, nil): "There is already a preset named “\(name)” outside the folders."
            case let .folderTaken(name): "There is already a folder named “\(name)”."
            }
        }
    }
}

/// Session-wide clipboard for adjustments, shared by every editor.
@Observable
public final class AdjustmentsClipboard {
    public static let shared = AdjustmentsClipboard()
    public private(set) var adjustments: AdjustmentSet?

    public func copy(_ adjustments: AdjustmentSet) {
        self.adjustments = adjustments
    }
}
