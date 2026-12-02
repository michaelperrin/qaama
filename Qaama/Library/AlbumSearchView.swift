import AppKit
import LibraryKit
import SwiftUI

/// An Add to Album search in progress: the photos to file and what is being typed.
struct AlbumSearchRequest: Identifiable {
    let id = UUID()
    let assetIDs: [LibraryAsset.ID]
    let model: PhotosAlbumPickerModel
}

/// The Add to Album search: a field for part of an album's name and, below it, the albums in their
/// folders, which open as in the sidebar; typing cuts the list down to the albums it finds, their
/// folders open. Return files the photos in the highlighted album (or opens the highlighted
/// folder), the arrow keys move the highlight, and while nothing is typed the left and right arrows
/// close and open folders. A click highlights a row and Add files the photos, as in a dialog;
/// a double click on an album adds at once, on a folder opens it, as does its chevron.
///
/// The keyboard stays in the field the whole time, as in a menu being typed in: the list is drawn
/// by hand so its highlight can follow the arrow keys without taking the focus.
struct AlbumSearchView: View {
    @Bindable var model: PhotosAlbumPickerModel
    let photoCount: Int
    let onPick: (PhotosAlbum) -> Void
    let onCancel: () -> Void

    /// Read once: the size being remembered while the sheet is resized mustn't feed back into it.
    @State private var openingSize = AlbumSearchSize.remembered

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Add to Album").font(.headline)
                Text(photoCount == 1 ? "1 photo" : "\(photoCount) photos")
                    .foregroundStyle(.secondary)
            }
            field
            results
            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("Add", action: pickHighlighted)
                    .keyboardShortcut(.defaultAction)
                    // Off on a folder: Return then reaches the field, which opens it.
                    .disabled(model.highlighted == nil)
            }
        }
        .padding(20)
        // Resizable: long album names are common, and more room shows more of them. A sheet is
        // only resizable when it is fitted to a content that is flexible; the ideal size is the
        // one it opens at, the one it was last given.
        .frame(minWidth: 380, idealWidth: openingSize.width, maxWidth: 900,
               minHeight: 280, idealHeight: openingSize.height, maxHeight: 1000)
        .presentationSizing(.fitted)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { AlbumSearchSize.remember($0) }
    }

    private var field: some View {
        SearchField(text: $model.query, prompt: "Album or folder name", onMove: { model.moveHighlight(by: $0) },
                    onMoveSideways: moveSideways, onSubmit: pickHighlighted)
    }

    private var results: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.rows) { row in
                        AlbumSearchRow(row: row, isHighlighted: row.id == model.highlightedID,
                                       select: { model.highlight(row.id) },
                                       activate: {
                                           model.highlight(row.id)
                                           pickHighlighted()
                                       },
                                       toggle: { model.toggle(row.id) })
                            .id(row.id)
                    }
                }
                .padding(4)
            }
            .onChange(of: model.highlightedID) { _, id in
                if let id {
                    proxy.scrollTo(id)
                }
            }
        }
        // Takes whatever height the sheet has beyond the field and the buttons.
        .frame(maxHeight: .infinity)
        .overlay {
            if model.rows.isEmpty {
                Text(model.albumCount == 0 ? "No Albums" : "No Albums Found")
                    .foregroundStyle(.secondary)
            }
        }
        .background(.background, in: .rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.separator) }
    }

    private func pickHighlighted() {
        if let album = model.activateHighlighted() {
            onPick(album)
        }
    }

    /// The left and right arrows walk the folders while nothing is typed; in a search they move
    /// the insertion point, and every folder is open anyway.
    private func moveSideways(_ direction: Int) -> Bool {
        guard model.query.isEmpty else { return false }
        if direction < 0 {
            model.collapseHighlighted()
        } else {
            model.expandHighlighted()
        }
        return true
    }
}

/// The size of the search sheet, kept between uses and sessions.
private enum AlbumSearchSize {
    private static let widthKey = "albumSearchWidth"
    private static let heightKey = "albumSearchHeight"
    /// Room for ten albums.
    private static let initial = CGSize(width: 480, height: 430)

    static var remembered: CGSize {
        let defaults = UserDefaults.standard
        let width = defaults.double(forKey: widthKey), height = defaults.double(forKey: heightKey)
        return width > 0 && height > 0 ? CGSize(width: width, height: height) : initial
    }

    static func remember(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        UserDefaults.standard.set(size.width, forKey: widthKey)
        UserDefaults.standard.set(size.height, forKey: heightKey)
    }
}

/// One row of the hierarchy, indented by its depth: an album or a folder with its disclosure. A click
/// highlights it, a double click adds to the album or opens the folder, as Return does.
private struct AlbumSearchRow: View {
    static let height: CGFloat = 26
    /// The indentation of a level, as in the sidebar.
    private static let indent: CGFloat = 16

    let row: PhotosAlbumPickerModel.Row
    let isHighlighted: Bool
    let select: () -> Void
    let activate: () -> Void
    let toggle: () -> Void

    var body: some View {
        HStack(spacing: 2) {
            disclosure
            HStack(spacing: 6) {
                Image(systemName: isFolder ? "folder" : "rectangle.stack")
                    .foregroundStyle(dimmed)
                    // Symbols differ in width: the titles stay aligned.
                    .frame(width: 20)
                Text(row.title)
                    .lineLimit(1)
                    // Long titles often differ by their end (a year): keep both ends.
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 4 + CGFloat(row.depth) * Self.indent)
        .padding(.trailing, 8)
        .frame(height: Self.height)
        // The colors of a selected row in a list that has the keyboard, as the system draws it.
        .foregroundStyle(isHighlighted ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor)) : AnyShapeStyle(.primary))
        .background(isHighlighted ? AnyShapeStyle(Color(nsColor: .selectedContentBackgroundColor)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 5))
        .contentShape(.rect)
        // Gestures, not a button: a view that takes no focus leaves the keyboard in the field. The
        // first click of a double click highlights at once, without waiting to tell them apart.
        .onTapGesture(perform: select)
        .simultaneousGesture(TapGesture(count: 2).onEnded(activate))
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, activate)
        // The whole of what may be truncated.
        .help((row.folders + [row.title]).joined(separator: " › "))
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
        .accessibilityValue(accessibilityState)
    }

    /// The chevron of a folder that holds something, turned down when open; room for it otherwise,
    /// so that titles of a level stay aligned.
    private var disclosure: some View {
        ZStack {
            if case let .folder(_, isExpanded, isEmpty) = row.kind, !isEmpty {
                Button(isExpanded ? "Collapse" : "Expand", systemImage: "chevron.right", action: toggle)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .foregroundStyle(dimmed)
                    .frame(width: 14, height: Self.height)
                    .contentShape(.rect)
            }
        }
        .frame(width: 14)
    }

    private var isFolder: Bool {
        if case .folder = row.kind {
            return true
        }
        return false
    }

    private var accessibilityState: String {
        guard case let .folder(_, isExpanded, isEmpty) = row.kind, !isEmpty else { return "" }
        return isExpanded ? "Expanded" : "Collapsed"
    }

    /// The color of what comes second to the title, on the highlight or off it.
    private var dimmed: AnyShapeStyle {
        isHighlighted ? AnyShapeStyle(Color(nsColor: .alternateSelectedControlTextColor).opacity(0.8)) : AnyShapeStyle(.secondary)
    }
}

#Preview("Album search") {
    let tree: [PhotosAlbumNode] = [
        .folder(id: "f1", title: "Travels", children: [
            .folder(id: "f2", title: "Asia", children: [.album(PhotosAlbum(id: "a1", title: "Japan 2024", kind: .user, estimatedCount: 0))]),
            .album(PhotosAlbum(id: "a2", title: "Iceland", kind: .user, estimatedCount: 0)),
        ]),
        .album(PhotosAlbum(id: "a3", title: "Portfolio", kind: .user, estimatedCount: 0)),
    ]
    AlbumSearchView(model: PhotosAlbumPickerModel(tree: tree), photoCount: 3, onPick: { _ in }, onCancel: {})
}
