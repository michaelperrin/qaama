import EditorKit
import LibraryKit
import SwiftUI
import UniformTypeIdentifiers

/// Export Unmodified Original, from the grid or the editor: set `request` to the photos, the user
/// chooses a folder, and a sheet shows the writing (`OriginalExportModel`). The sheet closes by
/// itself when every photo is written, and stays to list the failures otherwise.
struct OriginalExportFlow: ViewModifier {
    @Binding var request: [LibraryAsset]?
    let source: any LibrarySource
    @State private var model: OriginalExportModel?
    /// The photos asked for, kept apart: the dialog may clear `request` as it closes, before it reports.
    @State private var pending: [LibraryAsset] = []

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, assets in
                if let assets {
                    pending = assets
                }
            }
            // On a view of its own: the dialog's label and message would otherwise reach every file
            // dialog of the content (the editor's import of LUTs).
            .background {
                Color.clear
                    .fileImporter(isPresented: Binding(get: { request != nil }, set: {
                        if !$0 {
                            request = nil
                        }
                    }), allowedContentTypes: [.folder]) { result in
                        let assets = pending
                        guard case let .success(folder) = result, !assets.isEmpty else { return }
                        start(assets, to: folder)
                    }
                    .fileDialogConfirmationLabel("Export")
                    .fileDialogMessage("Choose a folder for the original files, written as they are, without their edits.")
            }
            .sheet(isPresented: Binding(get: { model != nil }, set: {
                if !$0 {
                    model = nil
                }
            })) {
                if let model {
                    PhotoBatchView(title: model.assets.count == 1 ? "Exporting Original" : "Exporting \(model.assets.count) Originals",
                                   summary: "\(model.writtenCount) of \(model.assets.count) photos exported.",
                                   completedCount: model.completedCount, count: model.assets.count, isFinished: model.isFinished,
                                   failures: model.failures, onStop: { model.cancel() }, onDone: { self.model = nil })
                }
            }
    }

    private func start(_ assets: [LibraryAsset], to folder: URL) {
        let model = OriginalExportModel(assets: assets, source: source)
        self.model = model
        Task {
            await model.run(to: folder)
            if model.failures.isEmpty {
                self.model = nil
            }
        }
    }
}
