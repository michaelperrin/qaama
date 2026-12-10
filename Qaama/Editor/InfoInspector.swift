import EditorKit
import ImageIOKit
import LibraryKit
import RenderEngine
import SwiftUI

/// The Info tab, laid out as the grid's Info panel: the histogram of the current edit, the photo's
/// rating, flag and keywords, what the file says about itself, the albums the photo is in, and a
/// map of where it was taken, where that place can also be set.
struct InfoInspector: View {
    let model: EditorModel

    var body: some View {
        Form {
            Section {
                HistogramView(histogram: model.histogram, clippingHighlight: Bindable(model).clippingHighlight)
                    .listRowInsets(EdgeInsets())
            }
            if let asset = model.asset {
                decisions(asset)
            }
            Section("Info") {
                InfoPanel(summary: InfoSummary(metadata: model.metadata), fileName: model.fileName,
                          // What was decoded: the listing of Photos may not know yet.
                          isRAW: model.sourceImage?.isRAW ?? model.asset?.isRAW ?? false,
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

    /// The model writes each change through the source as an undoable step; a failure shows as the
    /// warning sign of the editor's toolbar (`EditorErrorButton`).
    @ViewBuilder
    private func decisions(_ asset: LibraryAsset) -> some View {
        let capabilities = model.source.capabilities
        if DecisionsSection.isShown(in: capabilities) {
            let model = model
            DecisionsSection(capabilities: capabilities, rating: asset.rating, flag: asset.flag, keywords: model.keywords,
                             keywordsAreReady: model.keywordsAreKnown, assetIDs: [asset.id],
                             setRating: { value in Task { await model.setRating(value) } },
                             setFlag: { value in Task { await model.setFlag(value) } },
                             setKeywords: { leaves, tree in Task { await model.setKeywords(tree.withAncestors(leaves)) } })
        }
    }
}
