import LibraryKit
import SwiftUI
import UniformTypeIdentifiers

extension LibraryCatalog {
    /// The name the sidebar shows for a library.
    func title(of location: LibrarySelection) -> String {
        switch location {
        case .map: "Map"
        case let .capturePeriod(period): period.title()
        case let .keyword(keyword): keyword
        case .photos: "Photos"
        case let .photosAlbum(id): photosAlbums.album(id: id)?.title ?? "Album"
        case let .photosAlbumFolder(id): photosAlbums.folder(id: id)?.title ?? "Folder"
        case .recentlyDeleted: recentlyDeleted.displayName
        case .allFiles: allFiles.displayName
        case let .folder(id): folders.first { $0.id == id }?.displayName ?? "Folder"
        case let .subfolder(_, path): path.split(separator: "/").last.map(String.init) ?? "Folder"
        case let .filterPreset(id): filterPresets.preset(id: id)?.name ?? "Filter Preset"
        case let .device(id): cameras.source(id: id)?.displayName ?? "Device"
        case let .importRecord(id): cameras.history?.record(id: id)?.title ?? "Import"
        }
    }
}

/// Sidebar of libraries on the left, the selected library's grid on the right.
struct MainWindowView: View {
    let catalog: LibraryCatalog
    /// The library the app was left on, or Photos; none while the window asks where the photos are.
    @State private var selection: LibrarySelection? = PhotosUse.resolve() == .undecided ? nil : LastLibrary().selection ?? .photos
    /// Whether the window still shows the library it opened on: one that turns out to be gone
    /// (an album deleted in Photos, a folder removed) gives way to another (`LibraryCatalog.home`).
    @State private var isOpening = true
    @State private var isPickingFolder = false
    @State private var folderError: String?
    /// The map of each library shown on one, kept while the sidebar goes elsewhere.
    @State private var maps = PhotoMapModels()
    /// Whether the sidebar is shown, for its toggle to tell.
    @State private var columnVisibility = NavigationSplitViewVisibility.all
    /// The libraries the window showed one after the other, for Back and Forward, and how each one
    /// left for an album named in an Info panel was left.
    @State private var history = VisitHistory<LibrarySelection, LibraryPlace>()
    /// The place to put a library back in, between Back and the library's view showing.
    @State private var arrival = LibraryArrival(opening: LastLibrary())
    /// The filter preset being named: one saved from the Filter panel, or one renamed in the sidebar.
    @State private var presetDialog: FilterPresetDialog?
    @Environment(\.undoManager) private var undoManager
    @AppStorage(AppSettings.opensDevicesKey) private var opensDevices = true
    @AppStorage(PhotosUse.key) private var photosUse = PhotosUse.undecided

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(catalog: catalog, selection: $selection, visibility: $columnVisibility, presetDialog: $presetDialog,
                        addFolder: { isPickingFolder = true }, usePhotos: photosOffer)
                .navigationSplitViewColumnWidth(min: 180, ideal: 220)
        } detail: {
            detail
                // Albums named in an Info panel open through the sidebar's selection, with a way back.
                .environment(\.libraryVisits, LibraryVisits(albums: catalog.photosAlbums, location: selection, currentAlbumID: currentAlbumID, arrival: arrival,
                                                            back: backStep, forward: forwardStep, whole: wholeLibrary, show: show))
                .environment(\.filterPresetSaving, presetLibrary.map { library in
                    let shown = shownPreset
                    return FilterPresetSaving(shown: shown, saveAsNew: { settings in presetDialog = .new(library, settings) }, update: { settings in
                        if let shown {
                            catalog.filterPresets.update(shown.id, settings: settings, undoManager: undoManager)
                        }
                    })
                })
        }
        .filterPresetDialog($presetDialog, store: catalog.filterPresets)
        .onChange(of: selection) { before, location in
            // One more step back, unless Back or Forward led here, or the library left is gone.
            if let before, let location, isThere(before) {
                history.moved(from: before, to: location)
            }
            arrival.moved(to: location)
            isOpening = false
            LastLibrary().selection = location
        }
        .onChange(of: selection.flatMap(catalog.holds), initial: true) { _, held in
            if isOpening, held == false {
                selection = catalog.home()
            }
        }
        .onChange(of: catalog.usesPhotos) { photosTurned(on: catalog.usesPhotos) }
        .task { await catalog.load() }
        .onChange(of: catalog.cameras.sources.map(\.id)) { before, _ in devicesChanged(from: before) }
        .fileImporter(isPresented: $isPickingFolder, allowedContentTypes: [.folder]) { result in
            Task { await addFolder(result) }
        }
        // Told once, in the first window: the catalog on disk was left as it is.
        .alert("Catalog Not Opened", isPresented: Binding(get: { catalog.storeProblem != nil }, set: {
            if !$0 {
                catalog.storeProblem = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(catalog.storeProblem ?? "")
        }
        .alert("Couldn't Add Folder", isPresented: Binding(get: { folderError != nil }, set: {
            if !$0 {
                folderError = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(folderError ?? "")
        }
    }

    private var currentAlbumID: PhotosAlbum.ID? {
        if case let .photosAlbum(id) = selection {
            return id
        }
        return nil
    }

    /// Shows a library a link leads to (an album named in an Info panel, Show in All Photos),
    /// keeping the way back to what is on screen.
    private func show(_ destination: LibrarySelection, as place: LibraryPlace, leaving left: LibraryPlace) {
        guard let origin = selection else { return }
        history.visit(destination, from: origin, leaving: left)
        guard destination != origin else { return }
        arrival.expect(place, at: destination)
        selection = destination
    }

    /// Where Show in All Photos leads from the library on screen, and its title there.
    private var wholeLibrary: (library: WholeLibrary, title: String)? {
        guard let whole = selection.flatMap(catalog.wholeLibrary) else { return nil }
        let title = switch whole {
        case .one(.photos): "Show in All Photos"
        case .one(.allFiles): "Show in All Files"
        case let .one(library): "Show in “\(catalog.title(of: library))”"
        // Woven from several libraries: looking up which one holds each photo is left for the click.
        case .ofEachPhoto: "Show in Its Library"
        }
        return (whole, title)
    }

    /// Whether a library can still be gone back to: not an album deleted since, nor a card unplugged.
    private func isThere(_ location: LibrarySelection) -> Bool {
        catalog.holds(location) != false
    }

    /// Back to the library shown before the one on screen, as it was left; nil when there is none.
    private var backStep: VisitStep? {
        guard let selection, let origin = history.previous(from: selection, where: isThere) else { return nil }
        return VisitStep(help: origin == selection ? "Back to “\(catalog.title(of: origin))” as it was" : "Back to “\(catalog.title(of: origin))”") { place in
            go(to: history.goBack(from: selection, leaving: place, where: isThere))
        }
    }

    /// Forward again to the library Back was used from; nil when there is none.
    private var forwardStep: VisitStep? {
        guard let selection, let next = history.next(from: selection, where: isThere) else { return nil }
        return VisitStep(help: next == selection ? "Forward to “\(catalog.title(of: next))” as it was" : "Forward to “\(catalog.title(of: next))”") { place in
            go(to: history.goForward(from: selection, leaving: place, where: isThere))
        }
    }

    /// Shows the library a step of the history leads to. One left through a link is put back as it
    /// was (filters, selection, editor); the others find their grid where it was by themselves.
    /// Answers with the place to put the library on screen back in, when the step is that library.
    private func go(to step: (location: LibrarySelection, place: LibraryPlace?)?) -> LibraryPlace? {
        guard let step else { return nil }
        guard step.location != selection else { return step.place }
        if let place = step.place {
            arrival.expect(place, at: step.location)
        }
        selection = step.location
        return nil
    }

    /// The preset on screen, when the sidebar is on one.
    private var shownPreset: FilterPreset? {
        if case let .filterPreset(id) = selection {
            return catalog.filterPresets.preset(id: id)
        }
        return nil
    }

    /// The library a preset saved from what is on screen filters: the library shown, or the one of
    /// the preset shown. Nil for the map of every library, which lists no photo, and for a period
    /// of Dates or a keyword, which no preset can name.
    private var presetLibrary: FilterPreset.Library? {
        switch selection {
        case .photos: .photos
        case let .photosAlbum(id): .photosAlbum(id: id)
        case let .folder(id): .folder(id: id, path: nil)
        case let .subfolder(id, path): .folder(id: id, path: path)
        case let .filterPreset(id): catalog.filterPresets.preset(id: id)?.library
        // A folder of albums takes no preset for now: it is only looked at and edited.
        case .map, .capturePeriod, .keyword, .photosAlbumFolder, .recentlyDeleted, .allFiles, .device, .importRecord, nil: nil
        }
    }

    /// Nothing but a wait while the library the app opens on can't be told to be there yet: its
    /// folder or its album is listed a moment later.
    @ViewBuilder
    private var detail: some View {
        if let selection, !catalog.usesPhotos, catalog.isOfPhotos(selection) {
            // For the moment it takes to show another library.
            Color.clear
        } else if let selection, catalog.holds(selection) == nil {
            switch selection {
            case .photosAlbum, .photosAlbumFolder:
                AlbumsWaitingView(albums: catalog.photosAlbums)
            default:
                Color.clear
            }
        } else {
            shownLibrary
        }
    }

    @ViewBuilder
    private var shownLibrary: some View {
        switch selection {
        case .map:
            MapLibraryView(source: catalog.everywhere, maps: maps)
        case let .capturePeriod(period):
            DatesLibraryView(source: catalog.byDate, period: period, maps: maps)
        case let .keyword(keyword):
            KeywordLibraryView(source: catalog.byKeyword, keyword: keyword, tree: catalog.keywordTree.tree, maps: maps)
        case .photos:
            PhotosLibraryView(source: catalog.photos, albums: catalog.photosAlbums, albumEditor: catalog.photosAlbumEditor, maps: maps)
        case let .photosAlbum(id):
            if let album = catalog.photosAlbums.album(id: id) {
                PhotosLibraryView(source: catalog.photosSource(for: album), albums: catalog.photosAlbums, albumEditor: catalog.photosAlbumEditor,
                                  maps: maps)
                    .id(album.id)
            } else {
                ContentUnavailableView("Album Removed", systemImage: "rectangle.stack.badge.minus")
            }
        case let .photosAlbumFolder(id):
            if let folder = catalog.photosAlbums.folder(id: id) {
                PhotosLibraryView(source: catalog.photosSource(for: folder), albums: catalog.photosAlbums, albumEditor: catalog.photosAlbumEditor,
                                  maps: maps)
                    .id(folder.id)
            } else {
                ContentUnavailableView("Folder Removed", systemImage: "folder.badge.minus")
            }
        case .recentlyDeleted:
            PhotosLibraryView(source: catalog.recentlyDeleted, albums: catalog.photosAlbums, albumEditor: catalog.photosAlbumEditor)
        case .allFiles:
            AllFilesLibraryView(source: catalog.allFiles, maps: maps)
        case let .folder(id):
            folderView(id: id, path: nil)
        case let .subfolder(id, path):
            folderView(id: id, path: path)
        case let .filterPreset(id):
            if let preset = catalog.filterPresets.preset(id: id) {
                FilterPresetView(preset: preset, catalog: catalog, maps: maps)
                    .id(preset.id)
            } else {
                ContentUnavailableView("Filter Preset Removed", systemImage: "line.3.horizontal.decrease.circle")
            }
        case let .device(id):
            if let device = catalog.cameras.source(id: id) {
                CameraLibraryView(source: device, catalog: catalog)
                    .id(device.id)
            } else {
                ContentUnavailableView("Device Disconnected", systemImage: "sdcard",
                                       description: Text("Plug it in again to see its photos."))
            }
        case let .importRecord(id):
            if let record = catalog.cameras.history?.record(id: id) {
                ImportRecordView(record: record, catalog: catalog, maps: maps)
                    .id(record.id)
            } else {
                // Undone, or pushed out of the list by newer imports.
                ContentUnavailableView("Import No Longer Listed", systemImage: "square.and.arrow.down",
                                       description: Text("Its photos are still in the library they were imported into."))
            }
        case nil:
            if photosUse == .undecided {
                WelcomeView(usePhotos: usePhotos, addFolder: { isPickingFolder = true })
            } else if catalog.home() == nil {
                ContentUnavailableView {
                    Label("No Photos Yet", systemImage: "folder")
                } description: {
                    Text("Add a folder of photos to start.")
                } actions: {
                    Button("Add Folder…") { isPickingFolder = true }
                }
            } else {
                ContentUnavailableView("Select a Library", systemImage: "sidebar.left",
                                       description: Text("Choose a library in the sidebar."))
            }
        }
    }

    @ViewBuilder
    private func folderView(id: FolderLibrarySource.ID, path: String?) -> some View {
        if let folder = catalog.folders.first(where: { $0.id == id }) {
            FolderLibraryView(source: folder, path: path, maps: maps)
                .id(folder.id)
        } else {
            ContentUnavailableView("Folder Removed", systemImage: "folder.badge.minus")
        }
    }

    /// A card or a camera just plugged in is what one came for; a phone is plugged in for other
    /// reasons, and stays in the sidebar.
    private func devicesChanged(from before: [CameraLibrarySource.ID]) {
        guard opensDevices, let added = catalog.cameras.sources.first(where: { !before.contains($0.id) && $0.kind != .phone }) else { return }
        selection = .device(added.id)
    }

    /// Turned off or on in Settings: what showed the Photos library gives way, and a window that
    /// showed nothing has something to show.
    private func photosTurned(on usesPhotos: Bool) {
        if usesPhotos, selection == nil {
            selection = .photos
        } else if !usesPhotos, let shown = selection, catalog.isOfPhotos(shown) {
            selection = catalog.home()
        }
    }

    /// What turns the Photos library on from the sidebar, until the user has answered.
    private var photosOffer: (() -> Void)? {
        photosUse == .undecided ? { usePhotos() } : nil
    }

    /// The Photos library chosen on the first launch: showing it asks for access.
    private func usePhotos() {
        photosUse = .on
        catalog.usesPhotos = true
        selection = .photos
    }

    private func addFolder(_ result: Result<URL, Error>) async {
        do {
            let folder = try await catalog.addFolder(result.get())
            // A folder added first answers where the photos are; Settings has the Photos library.
            if photosUse == .undecided {
                photosUse = .off
            }
            selection = .folder(folder.id)
        } catch {
            folderError = error.localizedDescription
        }
    }
}
