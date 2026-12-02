import LibraryKit
import SwiftUI

/// The photos of every library given a keyword opened under Keywords, or a keyword under it, in one
/// grid woven by date. The view stays from keyword to keyword, as the one of Dates does from period
/// to period.
struct KeywordLibraryView: View {
    let source: CombinedLibrarySource
    let keyword: String
    let tree: KeywordTree
    var maps: PhotoMapModels?

    var body: some View {
        let scope = Self.scope(of: keyword, in: tree)
        Group {
            if source.isLoaded {
                LibraryContentView(source: source, maps: maps)
            } else {
                ProgressView("Loading photos…")
            }
        }
        .environment(\.libraryTitle, keyword)
        // Between two keywords the grid still lists the one left for a moment.
        .environment(\.listingIsCurrent, source.listedKeywords == scope)
        .task { await source.load() }
        // Again when a keyword is put under this one, or taken out of it.
        .onChange(of: scope, initial: true) { _, scope in source.query.keywordScope = scope }
    }

    /// The keyword and every keyword under it: a photo given only "Tit" shows under "Birds" too.
    static func scope(of keyword: String, in tree: KeywordTree) -> Set<String> {
        tree.descendants(of: keyword).union([keyword])
    }
}

#Preview {
    KeywordLibraryView(source: CombinedLibrarySource(displayName: "Keywords", members: [
        SampleLibrarySource(displayName: "A", idPrefix: "a"),
    ]), keyword: "Lapland", tree: KeywordTree())
        .frame(width: 900, height: 600)
}
