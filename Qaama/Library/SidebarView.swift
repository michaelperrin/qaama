import LibraryKit
import OSLog
import SwiftUI

/// Lists the map of every photo, the years and months they were taken in (Dates) and the keywords
/// they were given (Keywords, as a hierarchy), the cards
/// and cameras plugged in, then the Apple Photos library with its album hierarchy, the folders the
/// user added with their subdirectories, and the filter presets the user saved. The Photos and folder sections are outlines over `SidebarItem`, so every
/// row selects the same way.
///
/// Albums are managed from here: the context menus create albums and folders, rename them in
/// their row (as subfolders on disk are) and delete them,
/// photos dragged from the grid onto an album are added to it, and albums and folders are dragged
/// up or down, into a folder or out of it. Photos of a folder dragged onto another folder of the
/// same library, or one of its subfolders, move there.
struct SidebarView: View {
    let catalog: LibraryCatalog
    @Binding var selection: LibrarySelection?
    /// Whether the window shows this sidebar, for the toggle in its header.
    @Binding var visibility: NavigationSplitViewVisibility
    /// The filter preset the window asks a name for: set here to rename one.
    @Binding var presetDialog: FilterPresetDialog?
    let addFolder: () -> Void
    /// Turns the Photos library on, while the user hasn't said whether to use it (first launch).
    var usePhotos: (() -> Void)?

    /// The album question being asked: a name for a new album or folder, or a deletion to confirm.
    @State private var albumDialog: AlbumDialog?
    @State private var albumError: String?
    @State private var keywordError: String?
    @State private var moveError: String?
    @State private var ejectFailure: EjectFailure?
    /// The row whose name is being edited in place: an album, a folder of albums, a subfolder on disk.
    @State private var renamingID: SidebarItem.ID?
    @State private var renameError: String?
    /// The import being named, and what is typed for it.
    @State private var renamedImport: ImportRecord?
    @State private var importName = ""
    /// The row a drag is over, and the wait before a closed one opens: read by the row's tint alone.
    @State private var drops = SidebarDropState()
    /// The rows of the outlines that are open, by identifier: as the app was left, to begin with.
    @State private var expanded: Set<SidebarItem.ID> = SidebarExpansion().rows
    /// The sections collapsed from their header, by `SidebarSection`: as the app was left, too.
    @State private var collapsedSections: Set<String> = SidebarExpansion().collapsedSections
    /// What is typed in the field under Albums, which cuts the albums down to the ones it finds.
    @State private var albumFilter = ""
    /// The folders closed while the albums are filtered, where every folder found shows open.
    @State private var collapsedWhileFiltering: Set<SidebarItem.ID> = []
    /// What is typed in the field of the Folders section, which cuts the folders on disk down to the
    /// ones it finds, and those of them closed meanwhile, as for the albums.
    @State private var folderFilter = ""
    @State private var foldersCollapsedWhileFiltering: Set<SidebarItem.ID> = []
    /// Whether the sidebar scrolled to the selected row once already: the first time is the app
    /// opening on it.
    @State private var hasShownSelection = false
    /// What the list shows as selected: `selection`, given to it once its row is listed (see
    /// `showSelection(once:)`).
    @State private var listSelection: LibrarySelection?
    @Environment(\.undoManager) private var undoManager
    private static let logger = Logger(subsystem: "fr.michaelperrin.qaama", category: "SidebarView")

    var body: some View {
        let filteredAlbums = PhotosAlbumSearch.tree(catalog.photosAlbums.tree, filteredBy: albumFilter)
        let photosItems = photosItems(albums: nil), folderItems = folderItems, datesItem = datesItem, keywordsItem = keywordsItem
        let foundFolders = folderFilter.isEmpty ? folderItems : SidebarItem.found(in: folderItems, by: folderFilter)
        ScrollViewReader { scroll in
            list(photosItems: albumFilter.isEmpty ? photosItems : self.photosItems(albums: filteredAlbums),
                 albumFolders: albumFilter.isEmpty ? [] : Set(PhotosAlbumSearch.folderIDs(in: filteredAlbums).map(SidebarItem.filteredID)),
                 folderItems: foundFolders, hasFolders: !folderItems.isEmpty,
                 foldersFiltered: folderItems.contains { $0.children != nil } || folderItems.count > 1,
                 openFolders: folderFilter.isEmpty ? [] : SidebarItem.parentIDs(in: foundFolders),
                 datesItem: datesItem, keywordsItem: keywordsItem)
                // The rows above the selected one open when it is selected from elsewhere (the library the
                // app opens on, an album named in an Info panel), and once it is listed: the subfolders
                // come with the folder's scan, the albums with access to the library. Not again after
                // that, so a row closed over its selection stays closed. The rows are the unfiltered
                // ones: an album found by the filter doesn't open its folders for good, one clicked
                // does, so it is in its place once the filter is cleared. The sidebar then scrolls
                // to the row: to the middle the first time, as the app opens, then no further than
                // it takes to show it, which leaves a row that was clicked where it is.
                .onChange(of: selection.flatMap { SidebarItem.path(to: $0, in: [datesItem, keywordsItem] + photosItems + folderItems) }, initial: true) { _, path in
                    guard let row = path?.last else { return }
                    expanded.formUnion(path?.dropLast() ?? [])
                    show(row, with: scroll)
                    showSelection(once: row)
                }
                // A saved filter has no row above it, but sits below every album and folder.
                .onChange(of: shownPresetID.flatMap { id in catalog.filterPresets.preset(id: id)?.id }, initial: true) { _, id in
                    if let id {
                        show(id, with: scroll)
                    }
                }
        }
        .onChange(of: expanded) { SidebarExpansion().rows = expanded }
        // Selected from elsewhere: shown in the list at once where no outline row stands for it, and
        // once its row is listed otherwise (`showSelection(once:)`).
        .onChange(of: selection, initial: true) { _, new in
            if let new, !SidebarItem.isInOutline(new) {
                listSelection = new
            } else if listSelection != new {
                listSelection = nil
            }
        }
        .onChange(of: albumFilter) { collapsedWhileFiltering = [] }
        .onChange(of: folderFilter) { foldersCollapsedWhileFiltering = [] }
        .onChange(of: collapsedSections) { SidebarExpansion().collapsedSections = collapsedSections }
        // A library selected from elsewhere (the app opening on it, an import just done, a card
        // plugged in, an album named in an Info panel) opens its section; collapsing the section
        // over the library shown leaves it collapsed.
        .onChange(of: selection.flatMap(SidebarSection.init(holding:)), initial: true) { _, section in
            if let section {
                collapsedSections.remove(section.rawValue)
            }
        }
        // The years are read once Dates is opened, or a period of it is shown, not before.
        .onChange(of: expanded.contains(SidebarItem.datesID) || isShowingPeriod, initial: true) { _, needed in
            if needed {
                catalog.captureYears.start()
            }
        }
        // The same for the keywords, once Keywords is opened or one of them shown.
        .onChange(of: expanded.contains(SidebarItem.keywordsID) || isShowingKeyword, initial: true) { _, needed in
            if needed {
                catalog.keywords.start()
            }
        }
        .alert("Rename Import", isPresented: Binding(get: { renamedImport != nil }, set: {
            if !$0 {
                renamedImport = nil
            }
        }), presenting: renamedImport) { record in
            TextField(record.dateTitle, text: $importName)
            Button("Rename") { catalog.cameras.history?.rename(record.id, to: importName, undoManager: undoManager) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Leave the name empty to list the import under its date.")
        }
        .alert("Couldn't Move or Add the Photos", isPresented: Binding(get: { moveError != nil }, set: {
            if !$0 {
                moveError = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(moveError ?? "")
        }
        .alert("Couldn't Eject “\(ejectFailure?.deviceName ?? "")”", isPresented: Binding(get: { ejectFailure != nil }, set: {
            if !$0 {
                ejectFailure = nil
            }
        }), presenting: ejectFailure) { _ in
            Button("OK", role: .cancel) {}
        } message: { failure in
            Text(failure.reason)
        }
        .alert("Couldn't Move the Keyword", isPresented: Binding(get: { keywordError != nil }, set: {
            if !$0 {
                keywordError = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(keywordError ?? "")
        }
        .alert("Couldn't Rename the Folder", isPresented: Binding(get: { renameError != nil }, set: {
            if !$0 {
                renameError = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(renameError ?? "")
        }
        // A subfolder renamed, undone or redone: what named it by its path follows.
        .onChange(of: catalog.folders.compactMap(\.lastFolderRename)) { before, now in
            for rename in now where !before.contains(rename) {
                follow(rename)
            }
        }
        .alert("Couldn't Update the Albums", isPresented: Binding(get: { albumError != nil }, set: {
            if !$0 {
                albumError = nil
            }
        })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(albumError ?? "")
        }
    }

    /// Whether a section is open, for its header's disclosure button.
    private func isExpanded(_ section: SidebarSection) -> Binding<Bool> {
        Binding(get: { !collapsedSections.contains(section.rawValue) }, set: { isOpen in
            if isOpen {
                collapsedSections.remove(section.rawValue)
            } else {
                collapsedSections.insert(section.rawValue)
            }
        })
    }

    private var isShowingPeriod: Bool {
        if case .capturePeriod = selection {
            return true
        }
        return false
    }

    private var isShowingKeyword: Bool {
        if case .keyword = selection {
            return true
        }
        return false
    }

    /// The preset selected, if one is.
    private var shownPresetID: FilterPreset.ID? {
        if case let .filterPreset(id) = selection {
            return id
        }
        return nil
    }

    /// Gives the list the selection once the row standing for it had the time to be listed, with the
    /// rows above it open.
    ///
    /// Not at once: given while the rows above it were being inserted (the app opening on a
    /// subfolder, listed only once the folder is scanned), the list kept a row view of its own, drawn
    /// selected, which it no longer tracked; a click on another row then showed two selections, the
    /// orphan out of reach (an `NSTableRowView` more than the outline's rows, seen in its log,
    /// macOS 27.2). A bug of SwiftUI's outline: check with each system update whether this wait is
    /// still needed (see docs/PLAN.md).
    private func showSelection(once _: SidebarItem.ID) {
        guard listSelection != selection, let wanted = selection else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            // Selected elsewhere meanwhile: that selection gives itself to the list.
            guard selection == wanted else { return }
            listSelection = wanted
        }
    }

    /// Scrolls the sidebar to a row, once the rows above it had the time to open.
    private func show(_ row: some Hashable & Sendable, with scroll: ScrollViewProxy) {
        let anchor: UnitPoint? = hasShownSelection ? nil : .center
        hasShownSelection = true
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            scroll.scrollTo(row, anchor: anchor)
        }
    }

    /// The rows open in an outline with a filter field (the albums, the folders on disk). While it
    /// filters, every row found that holds others (`found`, by the identifiers of the filtered rows)
    /// shows open, unless closed since (`collapsed`), and none of that is kept: the filter cleared,
    /// the rows are as they were.
    private func expansion(showing found: Set<SidebarItem.ID>, collapsed: Binding<Set<SidebarItem.ID>>) -> Binding<Set<SidebarItem.ID>> {
        guard !found.isEmpty else { return $expanded }
        return Binding(get: { expanded.union(found).subtracting(collapsed.wrappedValue) }, set: { rows in
            collapsed.wrappedValue = found.subtracting(rows)
            expanded = rows.subtracting(found).union(expanded.intersection(found))
        })
    }

    /// The field of the Folders section: Return opens the first folder found.
    private func folderFilterField(found: [SidebarItem]) -> some View {
        SearchField(text: $folderFilter, prompt: "Filter Folders", controlSize: .regular, takesKeyboard: false, onSubmit: {
            if let folder = SidebarItem.firstSelection(in: found) {
                selection = folder
            }
        })
        .help("Show only the folders whose name, or the name of a folder they are in, holds what is typed")
        // A tool over the rows rather than a row: without it, its outline touched the rows around it.
        .padding(.vertical, 4)
    }

    /// The field under Albums: Return opens the first album found.
    private func albumFilterField(filteredAlbums: [SidebarItem]) -> some View {
        SearchField(text: $albumFilter, prompt: "Filter Albums", controlSize: .regular, takesKeyboard: false, onSubmit: {
            if let album = SidebarItem.firstSelection(in: filteredAlbums, albumsOnly: true) {
                selection = album
            }
        })
        .help("Show only the albums whose name, or the name of a folder they are in, holds what is typed")
        // A tool over the rows rather than a row: without it, its outline touched the rows around it.
        .padding(.vertical, 4)
    }

    /// The list itself, with its toolbar and the album dialogs.
    /// `folderItems` are the folders shown, those found while they are filtered (`openFolders` the
    /// ones of them holding others); `hasFolders` says whether any was added, `foldersFiltered`
    /// whether there are enough of them for a filter field.
    private func list(photosItems: [SidebarItem], albumFolders: Set<SidebarItem.ID>, folderItems: [SidebarItem], hasFolders: Bool,
                      foldersFiltered: Bool, openFolders: Set<SidebarItem.ID>, datesItem: SidebarItem, keywordsItem: SidebarItem) -> some View
    {
        // A click selects at once; a selection from elsewhere reaches the list once its row is
        // there (`showSelection(once:)`).
        List(selection: Binding(get: { listSelection }, set: { new in
            listSelection = new
            selection = new
        })) {
            // Above the sections: it shows what both of them list.
            Label("Map", systemImage: "map")
                .help(catalog.usesPhotos ? "Every photo of the Photos library and of the folders, where it was taken" : "Every photo of the folders, where it was taken")
                .tag(LibrarySelection.map)
            SidebarOutline(items: [datesItem, keywordsItem], expanded: $expanded) { item in
                row(item)
                    .contextMenu { keywordMenu(for: item) }
                    .modifier(SidebarDragSource(role: item.role))
            }
            // Once photos were imported: the last batches, by date, to go on with (rate, file in albums).
            let imports = catalog.shownImports
            if !imports.isEmpty {
                Section("Last Imports", isExpanded: isExpanded(.lastImports)) {
                    ForEach(imports) { record in
                        Label(record.title, systemImage: "square.and.arrow.down")
                            .badge(record.count)
                            .help(record.summary)
                            .tag(LibrarySelection.importRecord(record.id))
                            .contextMenu {
                                Button("Rename…") {
                                    importName = record.name ?? ""
                                    renamedImport = record
                                }
                            }
                    }
                }
            }
            // Only while one is plugged in, and at the top: a card just inserted is what one came for.
            if !catalog.cameras.sources.isEmpty {
                Section("Devices", isExpanded: isExpanded(.devices)) {
                    ForEach(catalog.cameras.sources) { device in
                        SidebarDeviceRow(device: device) { error in
                            ejectFailure = EjectFailure(deviceName: device.displayName, reason: error.localizedDescription)
                        }
                        .tag(LibrarySelection.device(device.id))
                    }
                }
            }
            // Gone when the app does without the Photos library (Settings).
            if catalog.usesPhotos {
                Section("Apple Photos", isExpanded: isExpanded(.applePhotos)) {
                    // Filtered, an index between two rows is among the albums found, not in the folder:
                    // albums are then only dropped onto a folder.
                    SidebarOutline(items: photosItems, expanded: expansion(showing: albumFolders, collapsed: $collapsedWhileFiltering),
                                   moveAlbum: albumFilter.isEmpty ? { moveAlbum($0, into: $1, at: $2) } : nil,
                                   albumsHeader: { albumFilterField(filteredAlbums: $0) })
                    { item in
                        row(item)
                            .contextMenu { albumMenu(for: item) }
                            .modifier(SidebarDragSource(role: item.role))
                    }
                }
            } else if let usePhotos {
                Section("Apple Photos", isExpanded: isExpanded(.applePhotos)) {
                    Button(action: usePhotos) {
                        Label("Use Apple Photos", systemImage: "photo.on.rectangle.angled")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Show the photos and the albums of your Photos library")
                    .selectionDisabled()
                }
            }
            Section("Folders", isExpanded: isExpanded(.folders)) {
                // Once there is more than one folder to pick from. First of the section, as the
                // albums' field is first under Albums: between All Files and the folders, it split
                // the rows in two. Outside of the outline, so that the rows it filters don't take
                // its place; All Files stays, it is no folder to find.
                if foldersFiltered {
                    folderFilterField(found: folderItems)
                        .selectionDisabled()
                }
                // Once there is a folder: every photo of them all, as one library.
                if hasFolders {
                    Label(catalog.allFiles.displayName, systemImage: "photo.stack")
                        .help("Every photo of the folders added, together")
                        .tag(LibrarySelection.allFiles)
                }
                if foldersFiltered, folderItems.isEmpty {
                    Text("No Folders Found")
                        .foregroundStyle(.secondary)
                        .selectionDisabled()
                }
                SidebarOutline(items: folderItems, expanded: expansion(showing: openFolders, collapsed: $foldersCollapsedWhileFiltering)) { item in
                    row(item)
                        .contextMenu {
                            if case let .folder(folder, path) = item.role {
                                Button("Show in Finder") { showInFinder(folder, path: path) }
                                Divider()
                            }
                            if let folder = item.folder {
                                Button("Rescan Folder") { folder.rescan() }
                                Button("Remove Folder", role: .destructive) { remove(folder) }
                            } else if item.isRenamable {
                                // A subfolder only: the folder added is named by the Finder, in a
                                // parent the app may not write in.
                                Button("Rename Folder") { renamingID = item.id }
                            }
                        }
                }
                // Last of the folders rather than at the top of the sidebar: it says what it adds
                // to. A row of its own, not a button in the header, where the section's disclosure
                // button sits over whatever is at the trailing edge.
                Button(action: addFolder) {
                    Label("Add Folder…", systemImage: "plus")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Add a folder of photos")
                .selectionDisabled()
            }
            // Only once there is one: the section is made from the Filter panel.
            let presets = catalog.shownPresets
            if !presets.isEmpty {
                Section("Saved Filters", isExpanded: isExpanded(.savedFilters)) {
                    ForEach(presets) { preset in
                        Label(preset.name, systemImage: "line.3.horizontal.decrease.circle")
                            .help("“\(catalog.title(of: LibrarySelection(preset.library)))”, filtered")
                            .tag(LibrarySelection.filterPreset(preset.id))
                            .contextMenu {
                                Button("Rename Preset…") { presetDialog = .rename(preset) }
                                Button("Delete Preset", role: .destructive) { delete(preset) }
                            }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        // Our own toggle instead of the system's: it shows whether the sidebar is there, as the
        // inspector's does at the other end of the toolbar.
        .toolbar(removing: .sidebarToggle)
        .toolbar {
            // At the trailing edge of the sidebar's header, where the system's toggle was.
            ToolbarSpacer(.flexible)
            ToolbarItem {
                SidebarVisibilityToggle(visibility: $visibility)
            }
        }
        // File › Add Folder…, as the button of the Folders section.
        .focusedSceneValue(\.addFolderAction, AddFolderAction(run: addFolder))
        // File › New Album… and New Album Folder…, at the top level; nil until the albums are listed.
        .focusedSceneValue(\.newAlbumAction, catalog.photosAlbums.isLoaded ? NewAlbumAction(
            newAlbum: { albumDialog = .newAlbum(folderID: nil, assetIDs: []) },
            newFolder: { albumDialog = .newFolder(parentID: nil) }
        ) : nil)
        .albumDialogs($albumDialog, editor: catalog.photosAlbumEditor, error: $albumError, onCreated: { asked, id in
            // The new album opens, empty, as in Photos; a folder has nothing to show.
            if case .newAlbum = asked {
                selection = .photosAlbum(id)
            }
        }, onDeleted: { deleted in
            // What was shown goes with the album, or with the folder it was in.
            switch (deleted, selection) {
            case let (.delete(album), .photosAlbum(id)) where id == album.id:
                selection = .photos
            case let (.deleteFolder(_, _, contents, _), .photosAlbum(id)) where contents.contains(id),
                 let (.deleteFolder(_, _, contents, _), .photosAlbumFolder(id)) where contents.contains(id):
                selection = .photos
            default:
                break
            }
        })
    }

    @ViewBuilder
    private func row(_ item: SidebarItem) -> some View {
        let label = label(item)
            .badge(item.badge ?? 0)
            .help(item.help ?? "")
            // The row as the selection draws it, indentation included: drawn by the label alone, it
            // was a small box around the icon and the name.
            .listRowBackground(DropTargetHighlight(id: item.id, drops: drops))
        if let selection = item.selection {
            label.tag(selection)
        } else {
            label.selectionDisabled()
        }
    }

    /// The row's label. An album's takes the photos dragged from the grid, over the whole row; a
    /// folder's and the Albums row take the albums and folders dragged onto them. A folder on disk
    /// takes the photos of its library, which move there, and images from other apps, copied in.
    @ViewBuilder
    private func label(_ item: SidebarItem) -> some View {
        switch item.role {
        case let .album(album):
            dropTarget(item)
                .onDrop(of: PhotoDrop.allTypes, delegate: PhotoDrop(target: "album \(album.title)", operation: { .copy }, isTargeted: { targeted(item, $0) },
                                                                    perform: { ids in file(ids, in: album) }, takeFiles: { providers in
                                                                        addFiles(providers, to: catalog.photosSource(for: album))
                                                                    }))
        case let .photosLibrary(album):
            // The app's own photos only when they are a folder's: those of Photos are in it already.
            dropTarget(item)
                .onDrop(of: PhotoDrop.allTypes, delegate: PhotoDrop(target: album?.title ?? "Photos", operation: {
                    InAppPhotoDrag.source is PhotosLibrarySource ? .forbidden : .copy
                }, isTargeted: { targeted(item, $0) }, perform: { ids in
                    copyIntoPhotos(ids, library: album.map { catalog.photosSource(for: $0) } ?? catalog.photos)
                }, takeFiles: { providers in
                    addFiles(providers, to: album.map { catalog.photosSource(for: $0) } ?? catalog.photos)
                }))
        case let .albumFolder(id):
            let drop = SidebarItemDrop(type: .qaamaAlbum, isTargeted: { isTargeted in
                targeted(item, isTargeted)
                springLoad(item, isTargeted)
            }, photosEntered: { springLoad(item, true, isRefused: true) },
            perform: { InAppSidebarDrag.album.map { moveAlbum($0.id, into: id, at: nil) } ?? false })
            dropTarget(item)
                .onDrop(of: drop.types, delegate: drop)
        case .albumsRoot:
            let drop = SidebarItemDrop(type: .qaamaAlbum, isTargeted: { targeted(item, $0) },
                                       perform: { InAppSidebarDrag.album.map { moveAlbum($0.id, into: nil, at: nil) } ?? false })
            dropTarget(item)
                .onDrop(of: drop.types, delegate: drop)
        case let .keyword(name):
            let drop = SidebarItemDrop(type: .qaamaKeyword, isTargeted: { isTargeted in
                targeted(item, isTargeted)
                springLoad(item, isTargeted)
            }, perform: { InAppSidebarDrag.keyword.map { moveKeyword($0.name, under: name) } ?? false })
            dropTarget(item)
                .onDrop(of: drop.types, delegate: drop)
        case .keywordsRoot:
            let drop = SidebarItemDrop(type: .qaamaKeyword, isTargeted: { targeted(item, $0) },
                                       perform: { InAppSidebarDrag.keyword.map { moveKeyword($0.name, under: nil) } ?? false })
            dropTarget(item)
                .onDrop(of: drop.types, delegate: drop)
        case let .folder(folder, path):
            // Within the folder the photos move; from elsewhere (Photos, another folder) they are copied.
            let drop = PhotoDrop(target: "folder \(folder.displayName)/\(path)", operation: {
                (InAppPhotoDrag.source as? FolderLibrarySource)?.id == folder.id ? .move : .copy
            }, isTargeted: { isTargeted in
                targeted(item, isTargeted)
                springLoad(item, isTargeted)
            }, perform: { ids in
                moveOrCopy(ids, into: path, of: folder)
            }, takeFiles: { providers in
                addFiles(providers, to: folder, path: path)
            })
            dropTarget(item)
                .onDrop(of: drop.types, delegate: drop)
        case .plain:
            Label(item.title, systemImage: item.symbol)
        }
    }

    /// A label that takes drops over the whole row; the row is tinted while something is dragged
    /// over it (`DropTargetHighlight`). A field covers its name while the row is renamed.
    ///
    /// Over the name, never in its place: the row keeps its size and its views. A row that grew
    /// (a field is taller than a name) or changed its views had SwiftUI reload it in AppKit's
    /// outline during a layout, which threw for a row holding others (a folder; seen twice on
    /// Rename Folder, macOS 27.2: `NSOutlineView reloadItem:reloadChildren:`, then
    /// `NSLayoutConstraint setActive:`).
    private func dropTarget(_ item: SidebarItem) -> some View {
        Label {
            Text(item.title)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(renamingID == item.id ? 0 : 1)
                .overlay {
                    if renamingID == item.id {
                        InlineNameField(name: item.title) { rename(item, to: $0) }
                    }
                }
        } icon: {
            Image(systemName: item.symbol)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    /// Ends the renaming of a row with the name typed (nil: given up). A name left blank or as it
    /// was changes nothing; otherwise the change is one undoable step.
    private func rename(_ item: SidebarItem, to typed: String?) {
        renamingID = nil
        guard let name = typed?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty, name != item.title else { return }
        Task {
            do {
                switch item.role {
                case let .album(album):
                    try await catalog.photosAlbumEditor.rename(album.id, isFolder: false, to: name, undoManager: undoManager)
                case let .albumFolder(id):
                    try await catalog.photosAlbumEditor.rename(id, isFolder: true, to: name, undoManager: undoManager)
                case let .folder(folder, path):
                    try await folder.renameFolder(at: path, to: name, undoManager: undoManager)
                case .plain, .albumsRoot, .keyword, .keywordsRoot, .photosLibrary:
                    break
                }
            } catch let error as PhotosAlbumError {
                albumError = error.localizedDescription
            } catch {
                renameError = error.localizedDescription
            }
        }
    }

    /// Shows a folder on disk, or its subfolder at `path`, selected in the folder it is in.
    private func showInFinder(_ folder: FolderLibrarySource, path: String) {
        guard let directory = try? folder.directory(at: path) else { return }
        FinderReveal.show([directory])
    }

    /// Moves the selection and the open rows naming a renamed subfolder, or one inside it, to its new path.
    private func follow(_ rename: FolderRename) {
        if let selection {
            let followed = rename.selection(after: selection)
            if followed != selection {
                self.selection = followed
            }
        }
        let prefix = "\(rename.folderID)/"
        expanded = Set(expanded.map { id in
            id.hasPrefix(prefix) ? prefix + rename.path(after: String(id.dropFirst(prefix.count))) : id
        })
    }

    private func targeted(_ item: SidebarItem, _ isTargeted: Bool) {
        if isTargeted {
            drops.targetID = item.id
            drops.stopWaiting(exceptFor: item.id)
        } else if drops.targetID == item.id {
            drops.targetID = nil
        }
    }

    /// Albums and folders are created where the click was: in the folder, or at the top level from
    /// the Albums row.
    @ViewBuilder
    private func albumMenu(for item: SidebarItem) -> some View {
        switch item.role {
        case .albumsRoot:
            Button("New Album…") { albumDialog = .newAlbum(folderID: nil, assetIDs: []) }
            Button("New Folder…") { albumDialog = .newFolder(parentID: nil) }
            Divider()
            AlbumOrderPicker(albums: catalog.photosAlbums, folderID: nil)
        case let .albumFolder(id):
            Button("New Album…") { albumDialog = .newAlbum(folderID: id, assetIDs: []) }
            Button("New Folder…") { albumDialog = .newFolder(parentID: id) }
            Divider()
            AlbumOrderPicker(albums: catalog.photosAlbums, folderID: id)
            Divider()
            Button("Rename Folder") { renamingID = item.id }
            Button("Delete Folder…", role: .destructive) {
                let contents = PhotosAlbumNode.folderContents(id, in: catalog.photosAlbums.tree)
                albumDialog = .deleteFolder(id: id, title: item.title, contents: contents?.ids ?? [id], albumCount: contents?.albumCount ?? 0)
            }
        case let .album(album):
            Button("Rename Album") { renamingID = item.id }
            Button("Delete Album…", role: .destructive) { albumDialog = .delete(album) }
        case .plain, .keyword, .keywordsRoot, .folder, .photosLibrary:
            EmptyView()
        }
    }

    /// A keyword under another can be put back at the top without dragging it.
    @ViewBuilder
    private func keywordMenu(for item: SidebarItem) -> some View {
        if case let .keyword(name) = item.role, catalog.keywordTree.tree.parent(of: name) != nil {
            Button("Move to Top Level") { moveKeyword(name, under: nil) }
        }
    }

    /// Opens a closed folder an album or photos are held over, after the system's spring-loading
    /// delay, as the Finder does: the folders and albums inside it can then take the drop.
    /// `isRefused` when the row itself doesn't take what is over it (see `SidebarDropState.wait`).
    private func springLoad(_ item: SidebarItem, _ isTargeted: Bool, isRefused: Bool = false) {
        guard isTargeted else {
            drops.stopWaiting(for: item.id)
            return
        }
        drops.stopWaiting(exceptFor: item.id)
        // Filtered, the folders of albums found show open already, and their rows aren't the ones kept
        // open; the filter leaves keywords and folders on disk alone.
        let isFiltered = switch item.role {
        case .albumFolder: !albumFilter.isEmpty
        case .folder: !folderFilter.isEmpty
        default: false
        }
        guard !isFiltered, item.children != nil, !expanded.contains(item.id), let delay = SpringLoading.delay else { return }
        drops.wait(for: item.id, delay: delay, isRefused: isRefused) { expanded.insert(item.id) }
    }

    /// Moves an album or a folder dropped in the albums: between two rows of a folder (nil: the top
    /// level) at `index`, or on the row of the folder (`index` nil), which puts it last there. Between
    /// two rows of a folder sorted by name or date, it goes in the folder, where the sort shows it.
    /// Returns whether the drop moves anything: not when it lands where it was, nor a folder in itself.
    @discardableResult
    private func moveAlbum(_ id: String, into folderID: String?, at index: Int?) -> Bool {
        let albums = catalog.photosAlbums
        let index = albums.order(in: folderID) == .custom ? index : nil
        guard let move = PhotosAlbumMove.dropping(id, into: folderID, at: index, in: albums.tree) else { return false }
        Task {
            do {
                try await catalog.photosAlbumEditor.move(move, undoManager: undoManager)
            } catch {
                albumError = error.localizedDescription
            }
        }
        return true
    }

    /// Puts a keyword dropped under Keywords under another (nil: at the top), rewriting the photos
    /// that hold it. Returns whether the drop moves anything: not where it already is, nor under
    /// itself or a keyword below it.
    @discardableResult
    private func moveKeyword(_ keyword: String, under parent: String?) -> Bool {
        let organizer = catalog.keywordOrganizer
        guard organizer.canMove(keyword, under: parent) else { return false }
        if let parent {
            expanded.insert(SidebarItem.keywordID(parent))
        }
        Task {
            do {
                try await organizer.move(keyword, under: parent, undoManager: undoManager)
            } catch {
                keywordError = error.localizedDescription
            }
        }
        return true
    }

    /// Copies the images dropped from another app on a folder on disk into it, or into its
    /// subfolder at `path`, as one undoable step.
    private func addFiles(_ providers: [NSItemProvider], to library: any LibrarySource, path: String = "") -> Bool {
        guard !providers.isEmpty else { return false }
        Task {
            let dropped = await DroppedImages.load(from: providers)
            defer { dropped.discard() }
            do {
                try await library.add(dropped.files, toFolder: path, undoManager: undoManager)
            } catch {
                moveError = error.localizedDescription
            }
        }
        return true
    }

    /// Photos dropped on an album: those of the Photos library join it, those of a folder are copied
    /// into the library and the album.
    private func file(_ ids: [LibraryAsset.ID], in album: PhotosAlbum) -> Bool {
        guard let source = InAppPhotoDrag.source else {
            add(ids, to: album)
            return true
        }
        let assets = source.assets(withIDs: ids)
        let inPhotos = assets.filter { source.hasAlbums(for: $0) }
        if !inPhotos.isEmpty {
            add(inPhotos.map(\.id), to: album)
        }
        copy(assets.filter { !source.hasAlbums(for: $0) }, from: source, to: catalog.photosSource(for: album))
        return true
    }

    /// Photos of a folder dropped on Photos or Favorites, copied into the library; those of the
    /// library are left alone.
    private func copyIntoPhotos(_ ids: [LibraryAsset.ID], library: PhotosLibrarySource) -> Bool {
        guard let source = InAppPhotoDrag.source else { return false }
        let others = source.assets(withIDs: ids).filter { !source.hasAlbums(for: $0) }
        guard !others.isEmpty else { return false }
        copy(others, from: source, to: library)
        return true
    }

    /// Photos dropped on a folder on disk: those of the folder move there, the others (of the
    /// Photos library, of another folder) are copied in.
    private func moveOrCopy(_ ids: [LibraryAsset.ID], into path: String, of folder: FolderLibrarySource) -> Bool {
        guard let source = InAppPhotoDrag.source else { return move(ids, into: path, of: folder) }
        let root = folder.folderURL.standardizedFileURL.path(percentEncoded: false)
        let assets = source.assets(withIDs: ids)
        let isOwn = { (asset: LibraryAsset) in
            source.fileURL(for: asset)?.standardizedFileURL.path(percentEncoded: false).hasPrefix(root + "/") == true
        }
        let own = assets.filter(isOwn)
        if !own.isEmpty {
            _ = move(own.map(\.id), into: path, of: folder)
        }
        copy(assets.filter { !isOwn($0) }, from: source, to: folder, path: path)
        return true
    }

    /// Copies photos of another library into `library` (into its folder at `path`, for folders), as
    /// one undoable step. Their files are written first, from iCloud for the Photos library.
    private func copy(_ assets: [LibraryAsset], from source: any LibrarySource, to library: any LibrarySource, path: String = "") {
        guard !assets.isEmpty else { return }
        Task {
            do {
                try await library.copy(assets, from: source, toFolder: path, undoManager: undoManager)
            } catch {
                moveError = error.localizedDescription
            }
        }
    }

    /// Moves photos dropped on a folder on disk into it, or into its subfolder at `path`. Photos of
    /// another library aren't moved, nor those already there: the folder looks them up itself.
    private func move(_ assetIDs: [LibraryAsset.ID], into path: String, of folder: FolderLibrarySource) -> Bool {
        guard !assetIDs.isEmpty else { return false }
        Task {
            do {
                let moved = try await folder.move(assetIDs, toFolder: path, undoManager: undoManager)
                if moved == 0 {
                    Self.logger.notice("Nothing moved to \(folder.displayName, privacy: .public)/\(path, privacy: .public): the photos are already there, or of another library")
                }
            } catch {
                moveError = error.localizedDescription
            }
        }
        return true
    }

    private func add(_ assetIDs: [LibraryAsset.ID], to album: PhotosAlbum) {
        guard !assetIDs.isEmpty else { return }
        Task {
            do {
                try await catalog.photosAlbumEditor.add(assetIDs, toAlbum: album.id, undoManager: undoManager)
            } catch {
                albumError = error.localizedDescription
            }
        }
    }

    // MARK: - Items

    /// The rows of the Photos section, with `albums` under Albums when they are filtered (nil: all
    /// of them).
    private func photosItems(albums filtered: [PhotosAlbumNode]?) -> [SidebarItem] {
        let albums = catalog.photosAlbums
        var items = [SidebarItem(id: "photos", title: "Photos", symbol: "photo.on.rectangle.angled", selection: .photos,
                                 role: .photosLibrary(album: nil))]
        if let favorites = albums.favorites {
            items.append(SidebarItem(id: favorites.id, title: favorites.title, symbol: "heart",
                                     selection: .photosAlbum(favorites.id), badge: favorites.estimatedCount,
                                     role: .photosLibrary(album: favorites)))
        }
        if albums.isLoaded {
            // Libraries can hold hundreds of albums: one collapsed root keeps the sidebar short. It is
            // there even without albums: its context menu creates the first one. Filtered down to no
            // album, it stays open: the filter is in it.
            let shown = filtered ?? albums.tree
            items.append(SidebarItem(id: "albums", title: "Albums", symbol: "rectangle.stack.badge.person.crop", selection: nil,
                                     badge: albums.albums.filter { $0.kind == .user }.count, role: .albumsRoot,
                                     children: albums.tree.isEmpty ? nil : shown.map { SidebarItem($0, filtered: filtered != nil) }))
        }
        // Only while it holds photos, or is being looked at: last, as in Photos.
        let deleted = catalog.photosTrash.ids.count
        if deleted > 0 || selection == .recentlyDeleted {
            items.append(SidebarItem(id: "recently-deleted", title: catalog.recentlyDeleted.displayName, symbol: "trash", selection: .recentlyDeleted,
                                     badge: deleted, help: "Photos deleted in Qaama, to restore or to delete from the Photos library"))
        }
        return items
    }

    /// Dates, with the years and months photos were taken in, newest first. Open but empty while
    /// they are read, so it can be opened before they are; a plain row once they are known to be none.
    private var datesItem: SidebarItem {
        let list = catalog.captureYears
        let years = list.years.map { year in
            SidebarItem(id: "\(SidebarItem.datesID)/\(year.year)", title: String(year.year), symbol: "calendar",
                        selection: .capturePeriod(.year(year.year)),
                        children: year.months.map { month in
                            SidebarItem(id: "\(SidebarItem.datesID)/\(year.year)/\(month)", title: CapturePeriod.monthName(month), symbol: "calendar",
                                        selection: .capturePeriod(.month(year: year.year, month: month)))
                        })
        }
        return SidebarItem(id: SidebarItem.datesID, title: "Dates", symbol: "calendar", selection: nil,
                           help: "The photos of every library by the year and the month they were taken",
                           children: list.isLoaded && years.isEmpty ? nil : years)
    }

    /// Keywords, with the keywords given to photos as a hierarchy, each under its parent. Open but
    /// empty while they are read, as Dates is; a plain row once they are known to be none.
    private var keywordsItem: SidebarItem {
        let list = catalog.keywords
        func items(_ nodes: [KeywordNode]) -> [SidebarItem] {
            nodes.map { node in
                SidebarItem(id: SidebarItem.keywordID(node.name), title: node.name, symbol: "tag", selection: .keyword(node.name),
                            role: .keyword(node.name), children: node.children.isEmpty ? nil : items(node.children))
            }
        }
        let keywords = items(catalog.keywordTree.tree.outline(known: list.keywords))
        return SidebarItem(id: SidebarItem.keywordsID, title: "Keywords", symbol: "tag", selection: nil,
                           help: "The photos of every library by the keywords they were given. Drag a keyword onto another to put it under it.",
                           role: .keywordsRoot, children: list.isLoaded && keywords.isEmpty ? nil : keywords)
    }

    private var folderItems: [SidebarItem] {
        catalog.folders.map { folder in
            SidebarItem(id: folder.id.uuidString, title: folder.displayName, symbol: "folder", selection: .folder(folder.id),
                        help: folder.folderURL.path(percentEncoded: false), folder: folder, role: .folder(folder, path: ""),
                        children: folder.subfolders.isEmpty ? nil : folder.subfolders.map { SidebarItem(folder: folder, node: $0) })
        }
    }

    /// Without asking: Edit › Undo brings the preset back. Its library takes its place on screen.
    private func delete(_ preset: FilterPreset) {
        if selection == .filterPreset(preset.id) {
            selection = LibrarySelection(preset.library)
        }
        catalog.filterPresets.delete(preset.id, undoManager: undoManager)
    }

    private func remove(_ folder: FolderLibrarySource) {
        switch selection {
        case .folder(folder.id), .subfolder(folder.id, _): selection = catalog.home(without: folder)
        default: break
        }
        Task { try? await catalog.removeFolder(folder) }
    }
}

/// The sections of the sidebar, each collapsible from its header as the Finder's are; the raw
/// value is what the preferences keep. Map, Dates and Keywords sit above them and don't collapse.
private enum SidebarSection: String {
    case lastImports = "last-imports"
    case devices
    case applePhotos = "apple-photos"
    case folders
    case savedFilters = "saved-filters"

    /// The section whose rows list `selection`; nil for Map, Dates and Keywords, in no section.
    init?(holding selection: LibrarySelection) {
        switch selection {
        case .map, .capturePeriod, .keyword: return nil
        case .importRecord: self = .lastImports
        case .device: self = .devices
        case .photos, .photosAlbum, .photosAlbumFolder, .recentlyDeleted: self = .applePhotos
        case .allFiles, .folder, .subfolder: self = .folders
        case .filterPreset: self = .savedFilters
        }
    }
}

/// A device that couldn't be ejected, for the alert that says why.
private struct EjectFailure {
    let deviceName: String
    let reason: String
}

/// The tint of the row something is dragged over, the shape and the color of the outline's own
/// drop highlight: the row's background spans the whole row, indentation included, and the
/// highlight sits 10 points in from either side, filled with the accent color (measured against it
/// with a probe, macOS 27.2). AppKit draws its highlight only while it aims at the row itself, not
/// near its top or bottom edge, where it aims between two rows, though SwiftUI still gives the drop
/// to the row: this one stands in for it there. Lighter, it showed which of the two was drawn.
/// Reads which row is targeted itself, so that only the tints change during a drag (see
/// `SidebarDropState`).
private struct DropTargetHighlight: View {
    let id: String
    let drops: SidebarDropState

    var body: some View {
        RoundedRectangle(cornerRadius: 8)
            .fill(drops.targetID == id ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear))
            .padding(.horizontal, 10)
    }
}

/// The Sort submenu of the Albums row (`folderID` nil) or of a folder of albums: the order its
/// albums and folders show in, the current one checked.
private struct AlbumOrderPicker: View {
    let albums: PhotosAlbumList
    let folderID: String?

    var body: some View {
        Picker("Sort", selection: Binding(get: { albums.order(in: folderID) }, set: { albums.setOrder($0, in: folderID) })) {
            ForEach(PhotosAlbumOrder.allCases, id: \.self) { order in
                Text(order.title).tag(order)
            }
        }
        .pickerStyle(.menu)
    }
}

private extension PhotosAlbumOrder {
    var title: String {
        switch self {
        case .name: "By Name"
        case .dateModified: "By Date Modified"
        case .custom: "By Custom Order"
        }
    }
}

/// The system's spring-loading setting (Accessibility › Pointer Control › Spring-loading), which
/// AppKit offers no API for: read from the global preferences it is kept in, with the system's
/// default delay when they say nothing.
private enum SpringLoading {
    /// The wait before a folder held over opens; nil when the user turned spring-loading off.
    static var delay: Duration? {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: "com.apple.springing.enabled") as? Bool == false {
            return nil
        }
        return .seconds(defaults.object(forKey: "com.apple.springing.delay") as? Double ?? 0.5)
    }
}

/// Makes an album, a folder of albums or a keyword draggable, to move it; other rows stay as they are.
///
/// Outermost on the row: the list then starts the drag itself, as for any row. With `badge` (or any
/// row modifier) applied over it, the list gave nothing to drag (seen with a probe, macOS 27.2).
private struct SidebarDragSource: ViewModifier {
    let role: SidebarItem.Role

    func body(content: Content) -> some View {
        if let id = role.movableID {
            content.draggable(InAppSidebarDrag.start(AlbumDrag(id: id)))
        } else if case let .keyword(name) = role {
            content.draggable(InAppSidebarDrag.start(KeywordDrag(name: name)))
        } else {
            content
        }
    }
}

/// An outline of the sidebar, as `OutlineGroup` draws one, but with the rows that are open kept by
/// the sidebar: `OutlineGroup` keeps them to itself, and a row selected from elsewhere stayed
/// hidden in its closed parent.
///
/// Among the albums, an album or a folder dropped between two rows goes there: the list draws the
/// line where it will go, and tells the level and the index.
private struct SidebarOutline<Row: View, AlbumsHeader: View>: View {
    let items: [SidebarItem]
    @Binding var expanded: Set<SidebarItem.ID>
    /// The row these items are listed under; `.plain` at the top of a section.
    var parent = SidebarItem.Role.plain
    /// Moves the album or folder `id` into a folder (nil: the top level) at an index among its rows.
    var moveAlbum: ((_ id: String, _ folderID: String?, _ index: Int) -> Void)?
    /// The first row under Albums, before the albums it is given: outside of their `ForEach`, so
    /// the index of an album dropped between two rows stays theirs.
    var albumsHeader: (([SidebarItem]) -> AlbumsHeader)?
    let row: (SidebarItem) -> Row

    var body: some View {
        if case let .some(folderID) = parent.albumContainer, let moveAlbum {
            rows.dropDestination(for: AlbumDrag.self) { drags, index in
                if let drag = drags.first {
                    moveAlbum(drag.id, folderID, index)
                }
            }
        } else {
            rows
        }
    }

    init(items: [SidebarItem], expanded: Binding<Set<SidebarItem.ID>>, parent: SidebarItem.Role = .plain,
         moveAlbum: ((_ id: String, _ folderID: String?, _ index: Int) -> Void)? = nil,
         albumsHeader: (([SidebarItem]) -> AlbumsHeader)?, @ViewBuilder row: @escaping (SidebarItem) -> Row)
    {
        self.items = items
        _expanded = expanded
        self.parent = parent
        self.moveAlbum = moveAlbum
        self.albumsHeader = albumsHeader
        self.row = row
    }

    private var rows: some DynamicViewContent {
        ForEach(items) { item in
            if let children = item.children {
                DisclosureGroup(isExpanded: Binding(get: { expanded.contains(item.id) }, set: { isOpen in
                    if isOpen {
                        expanded.insert(item.id)
                    } else {
                        expanded.remove(item.id)
                    }
                })) {
                    if case .albumsRoot = item.role, let albumsHeader {
                        albumsHeader(children)
                            .selectionDisabled()
                        if children.isEmpty {
                            Text("No Albums Found")
                                .foregroundStyle(.secondary)
                                .selectionDisabled()
                        }
                    }
                    // Never an outline with no rows: SwiftUI crashed on a drop into one (see the
                    // folders of albums in `SidebarItem`).
                    if !children.isEmpty {
                        SidebarOutline(items: children, expanded: $expanded, parent: item.role, moveAlbum: moveAlbum, albumsHeader: albumsHeader, row: row)
                    }
                } label: {
                    row(item)
                }
            } else {
                row(item)
            }
        }
    }
}

private extension SidebarOutline where AlbumsHeader == EmptyView {
    /// An outline without albums.
    init(items: [SidebarItem], expanded: Binding<Set<SidebarItem.ID>>, @ViewBuilder row: @escaping (SidebarItem) -> Row) {
        self.init(items: items, expanded: expanded, albumsHeader: nil, row: row)
    }
}

/// One row of the sidebar outline.
private struct SidebarItem: Identifiable {
    /// What the row stands for in the album hierarchy, which decides its context menu and whether
    /// photos can be dropped on it.
    enum Role {
        case plain
        /// The row holding every album and folder.
        case albumsRoot
        case albumFolder(id: String)
        /// An album of the user's, as opposed to Favorites.
        case album(PhotosAlbum)
        /// A keyword under Keywords, which can be dragged onto another, and the row of Keywords,
        /// which takes a keyword back to the top.
        case keyword(String)
        case keywordsRoot
        /// The Photos library (nil) or Favorites, which take images dropped from another app. The
        /// album rather than its source: the source is made on first use, not while rows are listed.
        case photosLibrary(album: PhotosAlbum?)
        /// A folder on disk, or one of its subfolders at `path` ("" for the folder itself), which
        /// takes the photos of the folder dragged onto it.
        case folder(FolderLibrarySource, path: String)

        /// The album or folder the row stands for, which can be dragged elsewhere among the albums.
        var movableID: String? {
            switch self {
            case let .album(album): album.id
            case let .albumFolder(id): id
            case .albumsRoot, .plain, .keyword, .keywordsRoot, .folder, .photosLibrary: nil
            }
        }

        /// The folder of albums whose rows are listed under this one: `.some(nil)` for the Albums
        /// row, which holds the top level; nil for a row that holds no albums.
        var albumContainer: String?? {
            switch self {
            case .albumsRoot: .some(nil)
            case let .albumFolder(id): .some(id)
            case .album, .plain, .keyword, .keywordsRoot, .folder, .photosLibrary: nil
            }
        }
    }

    /// Whether the row's name can be edited in place: an album or a folder of albums, or a
    /// subfolder on disk (not the folder added itself).
    var isRenamable: Bool {
        switch role {
        case .album, .albumFolder: true
        case let .folder(_, path): !path.isEmpty
        case .plain, .albumsRoot, .keyword, .keywordsRoot, .photosLibrary: false
        }
    }

    /// The row of Dates, which the years are listed under.
    static let datesID = "dates"
    /// The row of Keywords, which the keywords are listed under.
    static let keywordsID = "keywords"

    /// The row of a keyword: by its name alone, wherever it sits in the hierarchy, so a keyword put
    /// under another keeps its row.
    static func keywordID(_ keyword: String) -> ID {
        "\(keywordsID)/\(keyword)"
    }

    let id: String
    let title: String
    let symbol: String
    /// Nil for rows that only group others (the Albums root, Dates).
    let selection: LibrarySelection?
    var badge: Int?
    var help: String?
    var folder: FolderLibrarySource?
    var role = Role.plain
    var children: [SidebarItem]?

    init(id: String, title: String, symbol: String, selection: LibrarySelection?, badge: Int? = nil, help: String? = nil,
         folder: FolderLibrarySource? = nil, role: Role = .plain, children: [SidebarItem]? = nil)
    {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.selection = selection
        self.badge = badge.flatMap { $0 > 0 && $0 != NSNotFound ? $0 : nil }
        self.help = help
        self.folder = folder
        self.role = role
        self.children = children
    }

    /// Whether a row of an outline (Dates, Keywords, Apple Photos, Folders) stands for the
    /// selection, which may then be listed only later (a subfolder, once its folder is scanned);
    /// the others are rows of their own, there as soon as they are selected.
    static func isInOutline(_ selection: LibrarySelection) -> Bool {
        switch selection {
        case .capturePeriod, .keyword, .photos, .photosAlbum, .photosAlbumFolder, .recentlyDeleted, .folder, .subfolder: true
        case .map, .allFiles, .filterPreset, .device, .importRecord: false
        }
    }

    /// The rows of an outline a filter field finds (`OutlineSearch`): every row that can be selected
    /// can be found, by its name or the names of the rows it is in. Each stands under the identifier
    /// of a filtered row (`filteredID`).
    static func found(in items: [SidebarItem], by query: String) -> [SidebarItem] {
        OutlineSearch.filter(items, by: query, title: \.title, children: \.children, isPickable: { $0.selection != nil }) { item, kept in
            SidebarItem(id: filteredID(item.id), title: item.title, symbol: item.symbol, selection: item.selection, badge: item.badge,
                        help: item.help, folder: item.folder, role: item.role, children: kept.isEmpty ? nil : kept)
        }
    }

    /// The rows holding others, at any depth: those a filter shows open.
    static func parentIDs(in items: [SidebarItem]) -> Set<ID> {
        Set(items.flatMap { item in item.children.map { [item.id] + parentIDs(in: $0) } ?? [] })
    }

    /// The first row that can be selected, depth first: the album Return opens in a filtered list.
    /// `albumsOnly` passes over the folders of albums, shown for the albums they hold.
    static func firstSelection(in items: [SidebarItem], albumsOnly: Bool = false) -> LibrarySelection? {
        for item in items {
            let own = if albumsOnly, case .albumFolder = item.role {
                LibrarySelection?.none
            } else {
                item.selection
            }
            if let selection = own ?? item.children.flatMap({ firstSelection(in: $0, albumsOnly: albumsOnly) }) {
                return selection
            }
        }
        return nil
    }

    /// The row of `selection` after the rows to open for it to show, the outermost first; nil when
    /// no row stands for it (yet).
    static func path(to selection: LibrarySelection, in items: [SidebarItem]) -> [ID]? {
        for item in items {
            if item.selection == selection {
                return [item.id]
            }
            if let children = item.children, let below = path(to: selection, in: children) {
                return [item.id] + below
            }
        }
        return nil
    }

    /// The identifier of the row standing for an album or a folder of albums while they are filtered.
    ///
    /// Not the album's own: the filtered rows are other rows than the album tree's, which SwiftUI
    /// removes and inserts back when the filter comes and goes. With the same identifiers, clearing
    /// the filter closed at once the many folders it had opened, and SwiftUI's outline crashed
    /// closing them (an assertion in `ViewListTree.visitItem`; from about ten folders on, macOS
    /// 27.2, seen with a probe).
    static func filteredID(_ id: String) -> ID {
        "filtered/\(id)"
    }

    /// The row of an album or a folder of albums, and of what is in it; `filtered`, a row of the
    /// albums found by the filter (see `filteredID`). Its role names the album or the folder
    /// itself, whichever row it is.
    init(_ node: PhotosAlbumNode, filtered: Bool = false) {
        let rowID = filtered ? Self.filteredID(node.id) : node.id
        switch node {
        case let .album(album):
            self.init(id: rowID, title: album.title, symbol: "rectangle.stack", selection: .photosAlbum(album.id),
                      badge: album.estimatedCount, role: .album(album))
        case let .folder(id, title, children):
            // An empty folder is a plain row: albums are dropped onto it, and SwiftUI crashed on a
            // drop at the top of an open outline with no rows (macOS 27.2, seen with a probe). Selected,
            // it shows the photos of every album under it.
            self.init(id: rowID, title: title, symbol: "folder", selection: .photosAlbumFolder(id), role: .albumFolder(id: id),
                      children: children.isEmpty ? nil : children.map { SidebarItem($0, filtered: filtered) })
        }
    }

    init(folder: FolderLibrarySource, node: FolderNode) {
        self.init(id: "\(folder.id)/\(node.path)", title: node.name, symbol: "folder", selection: .subfolder(folder.id, node.path),
                  role: .folder(folder, path: node.path),
                  children: node.children.isEmpty ? nil : node.children.map { SidebarItem(folder: folder, node: $0) })
    }
}

#Preview {
    @Previewable @State var selection: LibrarySelection? = .photos
    SidebarView(catalog: LibraryCatalog(store: try! CatalogStore.inMemory()), selection: $selection, visibility: .constant(.all),
                presetDialog: .constant(nil)) {}
        .frame(width: 220, height: 400)
}
