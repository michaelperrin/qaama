import LibraryKit
import SwiftUI

/// What the Location items of the Image menu and of the thumbnails' context menu do.
enum LocationCommand {
    /// Opens the Location section of the Info panel, ready to search for a place.
    case assign
    case remove
    case revert
    /// Puts the place the photos share on `LocationClipboard`.
    case copy
    /// Gives the photos the place on `LocationClipboard`: copied here, or coordinates and maps' links
    /// copied elsewhere.
    case paste
}

/// Asks the Location section of the Info panel to start editing, from a menu: the photos it is for,
/// kept until the section showing those photos takes the request. The section may not exist yet
/// when it is asked (the inspector was hidden, the selection is changing).
@Observable
final class LocationEditRequest {
    private(set) var pending: Set<LibraryAsset.ID>?

    func ask(for ids: [LibraryAsset.ID]) {
        pending = Set(ids)
    }

    /// True, once, when the request is for these photos.
    func take(for ids: [LibraryAsset.ID]) -> Bool {
        guard let pending, pending == Set(ids) else { return false }
        self.pending = nil
        return true
    }
}

extension EnvironmentValues {
    /// The window's requests to edit a location; nil where no menu asks (previews).
    @Entry var locationEditRequest: LocationEditRequest?
}

/// What Image › Location acts on in the key window: the photo open in the editor, or the grid's
/// selection. Each item is nil when it can't act (the menu disables it).
struct LocationAction {
    var assign: (() -> Void)?
    var remove: (() -> Void)?
    /// Nil also where the library keeps no original location apart (Photos).
    var revert: (() -> Void)?
    /// Nil when the photos share no place.
    var copy: (() -> Void)?
    /// Nil when the pasteboard holds no text, which could be a place.
    var paste: (() -> Void)?
}

struct FocusedLocationKey: FocusedValueKey {
    typealias Value = LocationAction
}

extension FocusedValues {
    var locationAction: LocationAction? {
        get { self[FocusedLocationKey.self] }
        set { self[FocusedLocationKey.self] = newValue }
    }
}

/// The items of a Location submenu acting through a `LocationAction`: Image › Location, and the
/// context menu of the photo open in the editor. Each item is disabled where the action can't act.
/// The grid's context menu has its own, built for every thumbnail without reading the photos.
struct LocationMenuItems: View {
    let action: LocationAction?

    var body: some View {
        Button("Assign Location…") { action?.assign?() }
            .disabled(action?.assign == nil)
        Button("Remove Location") { action?.remove?() }
            .disabled(action?.remove == nil)
        Button("Revert to Original Location") { action?.revert?() }
            .disabled(action?.revert == nil)
        Divider()
        Button("Copy Location") { action?.copy?() }
            .disabled(action?.copy == nil)
        Button("Paste Location") { action?.paste?() }
            .disabled(action?.paste == nil)
    }
}
