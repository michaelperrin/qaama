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
                    OriginalExportView(model: model) { self.model = nil }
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

/// Progress of the originals being written, with Stop; then the photos that couldn't be.
struct OriginalExportView: View {
    let model: OriginalExportModel
    let onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.assets.count == 1 ? "Exporting Original" : "Exporting \(model.assets.count) Originals")
                .font(.headline)
            if model.isFinished {
                Text("\(model.writtenCount) of \(model.assets.count) photos exported.")
                List(model.failures) { failure in
                    Label {
                        Text("\(Text(failure.name).bold()): \(failure.message)")
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
                .frame(minHeight: 120)
            } else {
                ProgressView(value: Double(model.completedCount), total: Double(max(model.assets.count, 1)))
                // Originals in iCloud are downloaded first: the count says it is still going.
                Text("\(model.completedCount) of \(model.assets.count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            HStack {
                Spacer()
                if model.isFinished {
                    Button("Done", action: onDone)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Stop") { model.cancel() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding()
        .frame(width: 420)
    }
}
