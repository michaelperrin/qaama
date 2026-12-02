import LibraryKit
import SwiftUI

/// Rating, flag and keywords, to read and to change, for what the source can store: the same
/// section in the grid's Info panel and in the editor's Info tab. It shows the values it is given
/// and hands every change to its owner, which writes it (one photo or several) as an undoable step.
struct DecisionsSection: View {
    let capabilities: Set<LibraryCapability>
    /// The shared rating; nil when the photos differ ("Mixed").
    let rating: Int?
    /// The shared flag; nil when the photos differ.
    let flag: ItemFlag?
    /// The keywords every photo has.
    let keywords: [String]
    /// False until the keywords of these very photos are known: nothing to edit before that.
    var keywordsAreReady = true
    /// The photos shown, so that a keyword half typed stays with the photos it was typed for.
    let assetIDs: [LibraryAsset.ID]
    var errorMessage: String?
    let setRating: (Int) -> Void
    let setFlag: (ItemFlag) -> Void
    let setKeywords: ([String]) -> Void

    /// True when the source stores any of the three: otherwise the section is left out.
    static func isShown(in capabilities: Set<LibraryCapability>) -> Bool {
        !capabilities.isDisjoint(with: [.rating, .flag, .keywords])
    }

    var body: some View {
        Section {
            if capabilities.contains(.rating) {
                LabeledContent("Rating") {
                    HStack(spacing: 6) {
                        if rating == nil {
                            mixed
                        }
                        RatingView(rating: rating ?? 0, onChange: setRating)
                    }
                }
            }
            if capabilities.contains(.flag) {
                LabeledContent("Flag") {
                    HStack(spacing: 6) {
                        if flag == nil {
                            mixed
                        }
                        FlagView(flag: flag ?? .none, onChange: setFlag)
                    }
                }
            }
            if capabilities.contains(.keywords) {
                KeywordsField(keywords: keywordsAreReady ? keywords : [], onCommit: setKeywords)
                    .disabled(!keywordsAreReady)
                    .id(assetIDs)
                    .help(assetIDs.count > 1
                        ? "Keywords every selected photo has. One added here is added to all; one removed is removed from all."
                        : "Keywords (comma separated). Return or a comma saves.")
            }
            if let errorMessage {
                Text(errorMessage).font(.callout).foregroundStyle(.red)
            }
        } header: {
            if assetIDs.count > 1 {
                Text("\(assetIDs.count) Photos Selected")
            }
        }
    }

    private var mixed: some View {
        Text("Mixed").font(.callout).foregroundStyle(.tertiary)
    }
}
