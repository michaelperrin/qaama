import EditorKit
import RenderEngine
import SwiftUI

/// The Metal preview, with a loading indicator until the original is decoded, or why it couldn't be.
/// A video plays in its place (`VideoViewer`).
struct EditorCanvas: View {
    let model: EditorModel
    /// True once the current photo has been loading for long enough to say so. The canvas keeps
    /// showing the previous photo meanwhile, and most photos open before the indicator is due.
    @State private var isSlowToOpen = false

    private static let loadingIndicatorDelay = Duration.milliseconds(300)

    var body: some View {
        ZStack {
            Color.black
            if let renderer = model.renderer {
                MetalCanvasView(renderer: renderer,
                                draggedPhoto: model.canExport ? { OutgoingPhoto.dragged(editing: model) } : nil)
                    .disabled(model.isCropping || model.isEditingMask || model.isRetouching || model.isPickingNeutralGray)
                if model.isCropping {
                    CropOverlay(model: model)
                } else if model.isRetouching {
                    RetouchOverlay(model: model, renderer: renderer)
                } else if model.isPickingNeutralGray {
                    NeutralGrayOverlay(model: model, renderer: renderer)
                } else if model.isEditingMask {
                    MaskOverlay(model: model, renderer: renderer)
                }
            } else {
                Text("Metal is not available on this Mac.").foregroundStyle(.white)
            }
            if model.isVideo, let asset = model.asset {
                // Over the canvas, which stays in place for the photos on either side.
                VideoViewer(source: model.source, asset: asset)
            } else if !model.isOpen, let errorMessage = model.errorMessage {
                // In place of the photo: there is nothing else to show, and nothing to dismiss.
                ContentUnavailableView("Couldn't Open the Photo", systemImage: "exclamationmark.triangle", description: Text(errorMessage))
                    .environment(\.colorScheme, .dark)
            } else if isSlowToOpen, !model.isOpen {
                ProgressView("Opening original…").tint(.white).foregroundStyle(.white)
            }
        }
        .task(id: model.assetID) {
            isSlowToOpen = false
            try? await Task.sleep(for: Self.loadingIndicatorDelay)
            isSlowToOpen = !Task.isCancelled
        }
    }
}
