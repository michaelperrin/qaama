import LibraryKit
import SwiftUI

/// The albums the photos of an Info panel are in, each one click away: those of the photo, or with
/// several photos those they are all in, as for keywords. Shown for photos of a library that has
/// albums (Photos), in a window that can go to them. Shared by the grid's Info panel and the
/// editor's Info tab.
///
/// Only the albums of the sidebar are named: Favorites is a smart album, and the shared and synced
/// albums Photos also answers with can't be opened here.
///
/// A secondary click on an album offers to take the photos out of it, as does the cross that shows
/// at the end of its line while the pointer is over it.
struct AssetAlbumsSection: View {
    let source: any LibrarySource
    let assets: [LibraryAsset]

    /// The window's, when it has one: the albums read for a photo then stay on screen when the
    /// panel showing them gives way to another for the same photo (the grid's, the editor's).
    @Environment(\.assetAlbumsModel) private var sharedModel
    @State private var ownModel = AssetAlbumsModel()
    @Environment(\.albumNavigation) private var navigation

    private var model: AssetAlbumsModel {
        sharedModel ?? ownModel
    }

    /// What the albums are read for: these photos, and again when an album gains or loses photos.
    /// Not the photos themselves: a rating changes them, not where they are filed.
    private struct Reading: Hashable {
        let assetIDs: [LibraryAsset.ID]
        let contentVersion: Int
    }

    var body: some View {
        if let navigation, !assets.isEmpty, assets.allSatisfy(source.hasAlbums(for:)) {
            Section {
                if model.isShowing(assets), let ids = model.albumIDs {
                    let albums = PhotosAlbumSearch.Match.all(in: navigation.list.tree) { ids.contains($0.id) }
                    if albums.isEmpty {
                        Text(Self.noneText(count: assets.count)).foregroundStyle(.secondary)
                    }
                    ForEach(albums) { match in
                        let remove = navigation.remove.map { remove in
                            let ids = assets.map(\.id)
                            return { remove(match.album, ids) }
                        }
                        AlbumRow(match: match,
                                 open: match.id == navigation.currentID ? nil : { navigation.open(match.id) },
                                 remove: remove,
                                 removeTitle: Self.removeTitle(of: assets))
                            .contextMenu {
                                if let remove {
                                    Button(Self.removeTitle(of: assets), action: remove)
                                }
                            }
                    }
                } else {
                    // A line is kept while the albums are read (a few ms): the map below doesn't jump.
                    Text(Self.noneText(count: assets.count)).hidden()
                }
            } header: {
                Text(assets.count == 1 ? "Albums" : "Albums in Common")
                    // On the header: a modifier of the section would be applied to each of its rows.
                    .task(id: Reading(assetIDs: assets.map(\.id), contentVersion: navigation.list.contentVersion)) {
                        await model.show(assets, in: source)
                    }
            }
        }
    }

    /// As the grid's context menu says it.
    private static func removeTitle(of assets: [LibraryAsset]) -> String {
        assets.count == 1 ? "Remove from Album" : "Remove \(assets.count) \(MediaNoun(assets).title(count: assets.count)) from Album"
    }

    private static func noneText(count: Int) -> String {
        count == 1 ? "Not in any album" : "No album in common"
    }
}

extension EnvironmentValues {
    /// The albums of the photos shown in the window's Info panels, read once for the panels that
    /// take turns in its column; nil elsewhere, where each panel reads its own.
    @Entry var assetAlbumsModel: AssetAlbumsModel?
}

/// One album a photo is in: its title above the folders it is in. The whole line goes to the
/// album, which the arrow at its end tells. No link: the system's is a fixed blue, too loud next
/// to photos in a list that can be long.
///
/// Where the photos can be taken out of the album, a cross after the arrow does it. It shows only
/// while the pointer is over the line, as the remove buttons of the system's lists do, so a long
/// list stays quiet; its place is kept meanwhile, so the title doesn't move when it comes.
private struct AlbumRow: View {
    let match: PhotosAlbumSearch.Match
    /// Goes to the album; nil for the album on screen.
    let open: (() -> Void)?
    /// Takes the photos out of the album; nil where albums can't be changed.
    let remove: (() -> Void)?
    let removeTitle: String

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let open {
                    Button(action: open) {
                        HStack(spacing: 6) {
                            label
                            Image(systemName: "arrow.forward.circle")
                                .foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Shows the album")
                } else {
                    label
                }
            }
            // The whole of what may be truncated.
            .help((match.folders + [match.album.title]).joined(separator: " › "))
            .accessibilityActions {
                if let remove {
                    Button(removeTitle, action: remove)
                }
            }
            if let remove {
                Button(action: remove) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help(removeTitle)
                .opacity(isHovered ? 1 : 0)
                // VoiceOver takes it as an action of the album's line, above.
                .accessibilityHidden(true)
            }
        }
        .onHover { isHovered = $0 }
    }

    private var label: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "rectangle.stack")
                .foregroundStyle(.secondary)
                // The same column as the sidebar's symbols: the titles stay aligned.
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(match.album.title)
                    .lineLimit(1)
                    // Long titles often differ by their end (a year): keep both ends.
                    .truncationMode(.middle)
                if !match.folders.isEmpty {
                    Text(match.folders.joined(separator: " › "))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        // The folder the album is in matters most.
                        .truncationMode(.head)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A library whose first photos are filed in the albums of `previewAlbums`.
@MainActor private func previewSource() -> SampleLibrarySource {
    let source = SampleLibrarySource()
    source.albumIDsByAsset = ["sample-0": ["a1", "a2", "a3"], "sample-1": ["a3"]]
    return source
}

@MainActor private let previewAlbums = PhotosAlbumList(tree: [
    .folder(id: "f1", title: "Travels", children: [
        .folder(id: "f2", title: "Asia", children: [.album(PhotosAlbum(id: "a1", title: "Japan 2024", kind: .user, estimatedCount: 0))]),
        .album(PhotosAlbum(id: "a2", title: "Iceland", kind: .user, estimatedCount: 0)),
    ]),
    .album(PhotosAlbum(id: "a3", title: "Portfolio", kind: .user, estimatedCount: 0)),
])

#Preview("One photo, in the Portfolio album") {
    let source = previewSource()
    Form {
        AssetAlbumsSection(source: source, assets: [source.asset(id: "sample-0")!])
    }
    .formStyle(.grouped)
    .environment(\.albumNavigation, AlbumNavigation(list: previewAlbums, currentID: "a3", open: { _ in }))
    .frame(width: EditorInspector.width, height: 300)
}

#Preview("Several photos") {
    let source = previewSource()
    Form {
        AssetAlbumsSection(source: source, assets: ["sample-0", "sample-1"].compactMap { source.asset(id: $0) })
        AssetAlbumsSection(source: source, assets: [source.asset(id: "sample-2")!])
    }
    .formStyle(.grouped)
    .environment(\.albumNavigation, AlbumNavigation(list: previewAlbums, open: { _ in }))
    .frame(width: EditorInspector.width, height: 300)
}
