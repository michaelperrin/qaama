import LibraryKit
import SwiftUI

/// Every photo of every folder added, in one grid woven by date (All Files): each photo is still
/// its folder's, which every command on it reaches.
struct AllFilesLibraryView: View {
    let source: CombinedLibrarySource
    var maps: PhotoMapModels?

    var body: some View {
        Group {
            if source.isLoaded {
                LibraryContentView(source: source, maps: maps)
            } else {
                ProgressView("Loading photos…")
            }
        }
        .task { await source.load() }
    }
}

#Preview {
    AllFilesLibraryView(source: CombinedLibrarySource(displayName: "All Files", members: [
        SampleLibrarySource(displayName: "A", idPrefix: "a"), SampleLibrarySource(displayName: "B", daysApart: 2, idPrefix: "b"),
    ], listsEverything: true))
        .frame(width: 900, height: 600)
}
