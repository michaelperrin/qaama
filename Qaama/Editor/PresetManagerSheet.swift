import CoreTransferable
import EditorKit
import SwiftUI
import UniformTypeIdentifiers

/// The sheet that sorts the adjustment presets into folders: the folders, each opening on its
/// presets, then the presets outside them. A preset moves by being dragged onto a folder (or onto
/// a line of the folder it should join, the top level's included), or from its context menu;
/// names change in their line, as in the Finder, from the context menu, a double click or Return.
/// Every change is undoable, and deleting asks nothing.
struct PresetManagerSheet: View {
    let presets: PresetStore
    let onDone: () -> Void

    @Environment(\.undoManager) private var undoManager
    @State private var selection: Item?
    @State private var renaming: Item?
    /// Folders are open unless closed here, so a preset moved into one shows where it went.
    @State private var closedFolders: Set<String> = []
    /// The folder a dragged preset is over, drawn as the sidebar draws a drop target.
    @State private var targetedFolder: String?
    @State private var error: String?

    /// A line of the list.
    private enum Item: Hashable {
        case folder(String)
        case preset(Preset.ID)
    }

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                ForEach(presets.folders, id: \.self) { folder in
                    let held = presets.presets(in: folder)
                    // A folder without presets is a plain line: SwiftUI crashed on drops into an
                    // outline with no rows (see `SidebarOutline`).
                    if held.isEmpty {
                        folderRow(folder)
                    } else {
                        DisclosureGroup(isExpanded: expansion(of: folder)) {
                            ForEach(held) { presetRow($0) }
                        } label: {
                            folderRow(folder)
                        }
                    }
                }
                ForEach(presets.presets(in: nil)) { presetRow($0) }
            }
            .listStyle(.inset)
            .contextMenu(forSelectionType: Item.self) { items in
                if let item = items.first {
                    menu(for: item)
                }
            } primaryAction: { items in
                if items.count == 1 {
                    renaming = items.first
                }
            }
            .onDeleteCommand { selection.map(delete) }
            .overlay {
                if presets.presets.isEmpty, presets.folders.isEmpty {
                    ContentUnavailableView("No Presets", systemImage: "slider.horizontal.3",
                                           description: Text("Save the adjustments of a photo as a preset, then sort your presets into folders here."))
                }
            }
            Divider()
            HStack {
                Button("New Folder", action: newFolder)
                Spacer()
                Button("Done", action: onDone)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 380, height: 440)
        .onAppear { presets.reload() }
        .alert("Couldn't Change the Presets", isPresented: Binding(get: { error != nil }, set: {
            if !$0 {
                error = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    // MARK: - Lines

    private func folderRow(_ folder: String) -> some View {
        line(.folder(folder), name: folder, symbol: "folder")
            .dropDestination(for: PresetDrag.self) { drags, _ in
                move(drags, to: folder)
            } isTargeted: { isTargeted in
                if isTargeted {
                    targetedFolder = folder
                } else if targetedFolder == folder {
                    targetedFolder = nil
                }
            }
            .listRowBackground(RoundedRectangle(cornerRadius: 6)
                .fill(targetedFolder == folder ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear))
                .padding(.horizontal, 6))
    }

    /// A preset's line: dragged to move the preset, and taking presets dropped onto it into its
    /// own folder.
    private func presetRow(_ preset: Preset) -> some View {
        line(.preset(preset.id), name: preset.name, symbol: "slider.horizontal.3")
            .draggable(PresetDrag(id: preset.id))
            .dropDestination(for: PresetDrag.self) { drags, _ in
                _ = move(drags, to: preset.folder)
            }
    }

    private func line(_ item: Item, name: String, symbol: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .foregroundStyle(.secondary)
                .frame(width: 18)
            if renaming == item {
                InlineNameField(name: name) { typed in
                    renaming = nil
                    if let typed {
                        rename(item, to: typed)
                    }
                }
            } else {
                Text(verbatim: name)
                    .lineLimit(1)
            }
        }
        .tag(item)
    }

    @ViewBuilder
    private func menu(for item: Item) -> some View {
        Button("Rename") { renaming = item }
        if case let .preset(id) = item, let preset = preset(id) {
            Menu("Move To") {
                Button("No Folder") { perform { try presets.move(preset, to: nil, undoManager: undoManager) } }
                    .disabled(preset.folder == nil)
                if !presets.folders.isEmpty {
                    Divider()
                }
                ForEach(presets.folders, id: \.self) { folder in
                    Button(folder) { perform { try presets.move(preset, to: folder, undoManager: undoManager) } }
                        .disabled(preset.folder == folder)
                }
            }
        }
        Divider()
        Button("Delete", role: .destructive) { delete(item) }
    }

    // MARK: - Changes

    private func newFolder() {
        perform {
            let folder = try presets.createFolder(undoManager: undoManager)
            selection = .folder(folder)
            renaming = .folder(folder)
        }
    }

    private func rename(_ item: Item, to name: String) {
        perform {
            switch item {
            case let .folder(folder):
                let renamed = try presets.renameFolder(folder, to: name, undoManager: undoManager)
                selection = .folder(renamed)
                if closedFolders.remove(folder) != nil {
                    closedFolders.insert(renamed)
                }
            case let .preset(id):
                guard let preset = preset(id) else { return }
                selection = try .preset(presets.rename(preset, to: name, undoManager: undoManager).id)
            }
        }
    }

    private func delete(_ item: Item) {
        perform {
            switch item {
            case let .folder(folder): try presets.deleteFolder(folder, undoManager: undoManager)
            case let .preset(id): try preset(id).map { try presets.delete($0, undoManager: undoManager) }
            }
            selection = nil
        }
    }

    /// Moves the dragged presets into a folder (nil: the top level); those already there stay.
    private func move(_ drags: [PresetDrag], to folder: String?) -> Bool {
        let moved = drags.compactMap { preset($0.id) }.filter { $0.folder != folder }
        guard !moved.isEmpty else { return false }
        perform {
            for preset in moved {
                try presets.move(preset, to: folder, undoManager: undoManager)
            }
            if let folder {
                closedFolders.remove(folder)
            }
        }
        return true
    }

    private func perform(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func preset(_ id: Preset.ID) -> Preset? {
        presets.presets.first { $0.id == id }
    }

    private func expansion(of folder: String) -> Binding<Bool> {
        Binding(get: { !closedFolders.contains(folder) }, set: { isOpen in
            if isOpen {
                closedFolders.remove(folder)
            } else {
                closedFolders.insert(folder)
            }
        })
    }
}

nonisolated extension UTType {
    /// An adjustment preset dragged between folders, by identifier; declared in Info.plist.
    static let qaamaPreset = UTType(exportedAs: "fr.michaelperrin.qaama.preset")
}

/// An adjustment preset dragged in the sheet that sorts the presets, to move it to another folder.
/// Only Qaama sees it: the Finder would make a file of it.
nonisolated struct PresetDrag: Codable, Transferable {
    let id: Preset.ID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .qaamaPreset)
            .visibility(.ownProcess)
    }
}
