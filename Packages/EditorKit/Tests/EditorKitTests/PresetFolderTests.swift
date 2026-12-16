import EditModel
@testable import EditorKit
import Foundation
import Testing

@MainActor
struct PresetFolderTests {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent("PresetFolderTests-\(UUID().uuidString)")

    @Test func foldersHoldPresetsOnDisk() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PresetStore(directory: directory)
        try store.save(AdjustmentSet(exposure: 1), named: "Loose")
        let folder = try store.createFolder(named: " Travel / Summer ")
        #expect(folder == "Travel - Summer")
        try store.save(AdjustmentSet(contrast: 0.2), named: "Beach", in: folder)
        try store.createFolder(named: "Empty")

        let reopened = PresetStore(directory: directory)
        #expect(reopened.folders == ["Empty", "Travel - Summer"])
        #expect(reopened.presets.map(\.id) == ["Loose", "Travel - Summer/Beach"])
        #expect(reopened.presets(in: folder).map(\.name) == ["Beach"])
        #expect(reopened.presets(in: nil).map(\.name) == ["Loose"])
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Travel - Summer/Beach.json").path))
    }

    @Test func movesAndRenamesPresetsWithoutReplacingOthers() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PresetStore(directory: directory)
        try store.save(AdjustmentSet(exposure: 1), named: "Warm")
        try store.save(AdjustmentSet(exposure: -1), named: "Warm", in: "Film")
        let undo = Self.undoManager()

        let loose = try #require(store.presets(in: nil).first)
        #expect(throws: PresetStore.PresetError.nameTaken("Warm", folder: "Film")) {
            try step(undo) { try store.move(loose, to: "Film", undoManager: undo) }
        }
        try step(undo) { try store.rename(loose, to: "Golden", undoManager: undo) }
        try step(undo) { try store.move(#require(store.presets(in: nil).first), to: "Film", undoManager: undo) }
        #expect(store.presets.map(\.id) == ["Film/Golden", "Film/Warm"])
        #expect(store.presets.first?.adjustments.exposure == 1)
        #expect(undo.undoActionName == "Move Preset")

        undo.undo()
        #expect(store.presets.map(\.id) == ["Golden", "Film/Warm"])
        #expect(undo.redoActionName == "Move Preset")
        undo.undo()
        #expect(store.presets.map(\.id) == ["Warm", "Film/Warm"])
        undo.redo()
        #expect(store.presets.map(\.id) == ["Golden", "Film/Warm"])

        try step(undo) { try store.rename(#require(store.presets(in: nil).first), to: "golden", undoManager: undo) }
        #expect(store.presets(in: nil).map(\.name) == ["golden"], "a new case for the same name is a rename")
    }

    @Test func foldersAreCreatedRenamedAndDeletedUndoably() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PresetStore(directory: directory)
        let undo = Self.undoManager()
        #expect(try step(undo) { try store.createFolder(undoManager: undo) } == "untitled folder")
        #expect(try step(undo) { try store.createFolder(undoManager: undo) } == "untitled folder 2")
        #expect(throws: PresetStore.PresetError.folderTaken("untitled folder")) { try store.createFolder(named: "untitled folder") }
        #expect(throws: PresetStore.PresetError.hiddenFolderName) { try store.createFolder(named: ".hidden") }
        #expect(throws: PresetStore.PresetError.emptyFolderName) { try store.createFolder(named: "  ") }

        try step(undo) { try store.renameFolder("untitled folder", to: "Portraits", undoManager: undo) }
        try store.save(AdjustmentSet(saturation: -1), named: "Mono", in: "Portraits")
        #expect(throws: PresetStore.PresetError.folderTaken("untitled folder 2")) {
            try store.renameFolder("Portraits", to: "untitled folder 2")
        }

        try step(undo) { try store.deleteFolder("Portraits", undoManager: undo) }
        #expect(store.folders == ["untitled folder 2"] && store.presets.isEmpty)
        undo.undo()
        #expect(store.folders == ["Portraits", "untitled folder 2"])
        #expect(store.presets.map(\.id) == ["Portraits/Mono"] && store.presets.first?.adjustments.saturation == -1)
        #expect(undo.redoActionName == "Delete Folder")
        undo.redo()
        #expect(store.presets.isEmpty)
        undo.undo()

        undo.undo()
        #expect(store.folders == ["untitled folder", "untitled folder 2"], "the folder's presets went with its name")
        #expect(store.presets.map(\.id) == ["untitled folder/Mono"])
    }

    @Test func deletingAPresetIsUndoable() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = PresetStore(directory: directory)
        try store.save(AdjustmentSet(vibrance: 0.4), named: "Pop", in: "Color")
        let undo = Self.undoManager()
        try step(undo) { try store.delete(#require(store.presets.first), undoManager: undo) }
        #expect(store.presets.isEmpty && store.folders == ["Color"], "the folder stays, empty")
        undo.undo()
        #expect(store.presets.map(\.id) == ["Color/Pop"] && store.presets.first?.adjustments.vibrance == 0.4)
    }

    /// An undo manager whose steps are the tests' own, not the run loop's turns.
    private static func undoManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    @discardableResult
    private func step<T>(_ undo: UndoManager, _ change: () throws -> T) rethrows -> T {
        undo.beginUndoGrouping()
        defer { undo.endUndoGrouping() }
        return try change()
    }
}
