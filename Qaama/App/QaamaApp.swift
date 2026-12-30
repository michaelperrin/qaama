import EditModel
import LibraryKit
import OSLog
import RenderEngine
import SwiftUI

@main
struct QaamaApp: App {
    @NSApplicationDelegateAdaptor(AppTermination.self) private var termination
    @State private var catalog = Self.makeCatalog()
    /// What the Filter panel of each library shows, the same in every window.
    @State private var filterPanels = LibraryFilterPanels()
    /// Applied from both scenes, so a change in Settings reaches the app even with no window open.
    @AppStorage(AppSettings.appearanceKey) private var appearance = AppAppearance.system
    @AppStorage(AppSettings.chronologicalOrderKey) private var order = ChronologicalOrder.newestFirst
    @AppStorage(PhotosUse.key) private var photosUse = PhotosUse.undecided

    /// The catalog gets the rendering engine through a closure, so LibraryKit stays independent of it.
    private static func makeCatalog() -> LibraryCatalog {
        let store: CatalogStore
        var storeProblem: String?
        do {
            store = try CatalogStore(url: CatalogStore.defaultURL())
        } catch {
            // Without a catalog on disk the app still runs: the folders come from their own list
            // (`FolderList`) and are listed again into memory.
            Logger(subsystem: "fr.michaelperrin.qaama", category: "App").error("Catalog unavailable: \(error.localizedDescription, privacy: .public)")
            storeProblem = error.localizedDescription
            store = try! CatalogStore.inMemory()
        }
        // The DETR segmentation model ships in the bundle (Apache 2.0, see Resources/Models/README.md).
        ModelMasks.useSceneModel(at: Bundle.main.url(forResource: "DETRResnet50SemanticSegmentationF16", withExtension: "mlmodelc"))
        let catalog = LibraryCatalog(store: store, filterPresets: FilterPresetStore(fileURL: FilterPresetStore.defaultURL()),
                                     cameras: CameraDevices(browser: ImageCaptureBrowser(), history: ImportHistory(fileURL: ImportHistory.defaultURL())),
                                     importPresets: ImportPresetStore(fileURL: ImportPresetStore.defaultURL()),
                                     photosTrash: PhotosTrash(fileURL: PhotosTrash.defaultURL()),
                                     keywordTree: KeywordTreeStore(fileURL: KeywordTreeStore.defaultURL()),
                                     folderList: FolderList(fileURL: FolderList.defaultURL()))
        catalog.storeProblem = storeProblem
        // Before the first listing, so that no library is listed once the other way.
        catalog.chronologicalOrder = UserDefaults.standard.string(forKey: AppSettings.chronologicalOrderKey)
            .flatMap(ChronologicalOrder.init(rawValue:)) ?? .newestFirst
        // Before any window: nothing may ask for access to the Photos library without it.
        catalog.usesPhotos = PhotosUse.resolve() == .on
        catalog.previewRenderer = { input, recipeData in
            let recipe = try EditRecipe(jsonData: recipeData)
            return try await EditRenderer.jpeg(imageURL: input.imageURL, image: input.image, recipe: recipe)
        }
        return catalog
    }

    var body: some Scene {
        WindowGroup("Qaama") {
            MainWindowView(catalog: catalog)
                .frame(minWidth: 900, minHeight: 550)
                .environment(filterPanels)
                .environment(\.keywordVocabulary, KeywordVocabulary(catalog))
                .onChange(of: appearance, initial: true) { appearance.apply() }
                .onChange(of: order) { catalog.chronologicalOrder = order }
                .onChange(of: photosUse) { catalog.usesPhotos = photosUse == .on }
        }
        .windowStyle(.automatic)
        .commands { EditorCommands() }
        Settings {
            SettingsView()
                .onChange(of: appearance, initial: true) { appearance.apply() }
                .onChange(of: order) { catalog.chronologicalOrder = order }
                .onChange(of: photosUse) { catalog.usesPhotos = photosUse == .on }
        }
    }
}
