import LibraryKit
import SwiftUI

/// Duplicating, deleting, restoring and filing photos in a new folder: what Image › Duplicate,
/// Delete, Restore and New Folder with Selection act on in the key window (the photo open in the
/// editor, or the grid's selection), and what the context menu of the open photo offers. The photos
/// are looked up when an item is chosen.
struct PhotoFilingAction {
    /// How many photos the items act on, for their titles.
    let count: Int
    /// Nil where the library can't copy a photo.
    let duplicate: (() -> Void)?
    /// Asks for confirmation first. Nil where the library can't delete a photo.
    let delete: (() -> Void)?
    /// Nil but in Recently Deleted, where photos are put back in the library.
    var restore: (() -> Void)?
    /// Asks a name, then moves the photos into a new folder. Nil but in a folder's grid.
    var newFolder: (() -> Void)?

    /// The Finder's own name for the command.
    static let newFolderTitle = "New Folder with Selection…"

    static func duplicateTitle(count: Int) -> String {
        count > 1 ? "Duplicate \(count) Photos" : "Duplicate Photo"
    }

    static func deleteTitle(count: Int) -> String {
        count > 1 ? "Delete \(count) Photos" : "Delete Photo"
    }

    static func restoreTitle(count: Int) -> String {
        count > 1 ? "Restore \(count) Photos" : "Restore Photo"
    }
}

/// Photos about to be deleted, waiting for the user's confirmation, with what the library says
/// deleting them does (`LibrarySource.deletionNotice(for:)`).
struct DeletionRequest {
    let assets: [LibraryAsset]
    let notice: String

    var title: String {
        assets.count == 1 ? "Delete this photo?" : "Delete \(assets.count.formatted()) photos?"
    }
}

extension View {
    /// Asks to confirm the deletion set in `request`, then calls `onConfirm` with its photos.
    ///
    /// The user chose Delete themselves, so the button isn't styled as destructive and Return
    /// confirms, as the guidelines ask for an action deliberately chosen. Libraries where the
    /// system asks by itself (Photos) never get here.
    func deletionConfirmation(_ request: Binding<DeletionRequest?>, onConfirm: @escaping ([LibraryAsset]) -> Void) -> some View {
        alert(request.wrappedValue?.title ?? "", isPresented: Binding(get: { request.wrappedValue != nil }, set: {
            if !$0 {
                request.wrappedValue = nil
            }
        }), presenting: request.wrappedValue) { asked in
            Button("Delete") { onConfirm(asked.assets) }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: { asked in
            Text(asked.notice)
        }
    }
}

/// Photos about to go into a new folder of their library (New Folder with Selection), waiting for
/// its name: the folder is made in the one the grid shows.
struct NewFolderRequest {
    let assetIDs: [LibraryAsset.ID]
    /// Where the folder is made, from the library's root ("" for the root).
    let parentPath: String
    /// The name of that folder, for the question.
    let parentName: String

    var message: String {
        let photos = assetIDs.count == 1 ? "The photo goes" : "The \(assetIDs.count.formatted()) photos go"
        return "\(photos) into a new folder in “\(parentName)”, with \(assetIDs.count == 1 ? "its edit" : "their edits") and decisions."
    }
}

extension View {
    /// Asks the name of the folder `request` makes, then calls `onCreate` with it. Create stays
    /// unavailable while the name is empty; the library tells what else it refuses.
    func newFolderDialog(_ request: Binding<NewFolderRequest?>, name: Binding<String>,
                         onCreate: @escaping (NewFolderRequest, String) -> Void) -> some View
    {
        alert("New Folder with Selection", isPresented: Binding(get: { request.wrappedValue != nil }, set: {
            if !$0 {
                request.wrappedValue = nil
            }
        }), presenting: request.wrappedValue) { asked in
            TextField("Folder Name", text: name)
            Button("Create") { onCreate(asked, name.wrappedValue) }
                .keyboardShortcut(.defaultAction)
                .disabled(name.wrappedValue.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: { asked in
            Text(asked.message)
        }
    }
}
