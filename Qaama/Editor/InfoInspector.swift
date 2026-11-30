import EditorKit
import ImageIOKit
import LibraryKit
import SwiftUI

/// The Info tab: the histogram of the current edit, what the file says about itself, the albums
/// the photo is in, and a map of where it was taken, where that place can also be set.
struct InfoInspector: View {
    let model: EditorModel

    var body: some View {
        Form {
            Section {
                HistogramView(histogram: model.histogram, clippingHighlight: Bindable(model).clippingHighlight)
                    .listRowInsets(EdgeInsets())
            }
            Section("Info") {
                InfoPanel(summary: InfoSummary(metadata: model.metadata), fileName: model.baseName,
                          onShowInFinder: model.asset.flatMap(model.source.fileURL(for:)).map { url in { FinderReveal.show([url]) } })
            }
            if let asset = model.asset {
                AssetAlbumsSection(source: model.source, assets: [asset])
                if LocationSection.isShown(for: [asset], in: model.source) {
                    LocationSection(source: model.source, assets: [asset])
                }
            }
        }
        .formStyle(.grouped)
    }
}
