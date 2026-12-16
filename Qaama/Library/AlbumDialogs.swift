import LibraryKit
import SwiftUI

/// A question about albums waiting for the user's answer: the name of a new album or folder, or
/// the confirmation of the deletion of an album or a folder.
enum AlbumDialog {
    /// A new album in a folder (nil: at the top level), holding these photos.
    case newAlbum(folderID: String?, assetIDs: [LibraryAsset.ID])
    /// A new folder of albums in another folder (nil: at the top level).
    case newFolder(parentID: String?)
    case delete(PhotosAlbum)
    /// A folder of albums, with the identifiers of everything in it (its own included) and how many
    /// albums go with it.
    case deleteFolder(id: String, title: String, contents: Set<String>, albumCount: Int)

    fileprivate var isNaming: Bool {
        switch self {
        case .newAlbum, .newFolder: true
        case .delete, .deleteFolder: false
        }
    }

    fileprivate var defaultName: String {
        if case .newFolder = self {
            return "Untitled Folder"
        }
        return "Untitled Album"
    }
}

extension View {
    /// Shows the dialog set in `dialog` and makes the change once answered, as one undoable step.
    /// `editor` is nil where there are no albums: nothing is ever shown then.
    func albumDialogs(_ dialog: Binding<AlbumDialog?>, editor: PhotosAlbumEditor?, error: Binding<String?>,
                      onCreated: @escaping (AlbumDialog, String) -> Void = { _, _ in },
                      onDeleted: @escaping (AlbumDialog) -> Void = { _ in }) -> some View
    {
        modifier(AlbumDialogs(dialog: dialog, editor: editor, error: error, onCreated: onCreated, onDeleted: onDeleted))
    }
}

/// Asks for the name of a new album or folder, or confirms the deletion of an album or a folder, then has the
/// editor make the change. Shared by the sidebar and the grid.
private struct AlbumDialogs: ViewModifier {
    @Binding var dialog: AlbumDialog?
    let editor: PhotosAlbumEditor?
    /// Where a failure is reported; the caller shows it.
    @Binding var error: String?
    /// Called with what was asked for and the identifier of the album or folder created.
    let onCreated: (AlbumDialog, String) -> Void
    /// Called with what was deleted, once it is.
    let onDeleted: (AlbumDialog) -> Void

    @State private var name = ""
    @Environment(\.undoManager) private var undoManager

    func body(content: Content) -> some View {
        content
            .alert(namingTitle, isPresented: isPresented { $0.isNaming }, presenting: dialog) { asked in
                TextField("Name", text: $name)
                Button("Create") { create(asked) }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(deletionTitle, isPresented: isPresented { !$0.isNaming }, titleVisibility: .visible, presenting: dialog) { asked in
                switch asked {
                case .delete:
                    Button("Delete Album", role: .destructive) { delete(asked) }
                case .deleteFolder:
                    Button("Delete Folder", role: .destructive) { delete(asked) }
                case .newAlbum, .newFolder:
                    EmptyView()
                }
                Button("Cancel", role: .cancel) {}
            } message: { asked in
                Text(deletionMessage(asked))
            }
            .onChange(of: dialog?.isNaming) { _, isNaming in
                if isNaming == true, let dialog {
                    name = dialog.defaultName
                }
            }
    }

    private func isPresented(_ matches: @escaping (AlbumDialog) -> Bool) -> Binding<Bool> {
        Binding(get: { dialog.map(matches) ?? false }, set: {
            if !$0 {
                dialog = nil
            }
        })
    }

    private var namingTitle: String {
        if case .newFolder = dialog {
            return "New Folder"
        }
        return "New Album"
    }

    private var deletionTitle: String {
        switch dialog {
        case let .delete(album): "Delete the album “\(album.title)”?"
        case let .deleteFolder(_, title, _, _): "Delete the folder “\(title)”?"
        case .newAlbum, .newFolder, nil: ""
        }
    }

    private func deletionMessage(_ asked: AlbumDialog) -> String {
        guard case let .deleteFolder(_, _, _, albumCount) = asked, albumCount > 0 else {
            return "The photos stay in your library."
        }
        let albums = albumCount == 1 ? "The album in it is" : "The \(albumCount) albums in it are"
        return "\(albums) deleted too. The photos stay in your library."
    }

    private func create(_ asked: AlbumDialog) {
        guard let editor else { return }
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = typed.isEmpty ? asked.defaultName : typed
        Task {
            do {
                switch asked {
                case let .newAlbum(folderID, assetIDs):
                    let id = try await editor.createAlbum(titled: title, inFolder: folderID, containing: assetIDs, undoManager: undoManager)
                    onCreated(asked, id)
                case let .newFolder(parentID):
                    let id = try await editor.createFolder(titled: title, inFolder: parentID, undoManager: undoManager)
                    onCreated(asked, id)
                case .delete, .deleteFolder:
                    break
                }
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func delete(_ asked: AlbumDialog) {
        guard let editor else { return }
        Task {
            do {
                switch asked {
                case let .delete(album):
                    try await editor.deleteAlbum(id: album.id, undoManager: undoManager)
                case let .deleteFolder(id, _, _, _):
                    try await editor.deleteFolder(id: id, undoManager: undoManager)
                case .newAlbum, .newFolder:
                    return
                }
                onDeleted(asked)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
