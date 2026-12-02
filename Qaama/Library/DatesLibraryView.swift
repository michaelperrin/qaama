import LibraryKit
import SwiftUI

/// The photos of every library taken in a year or a month opened under Dates, in one grid woven by
/// date. The view stays from period to period, as a folder's does from subdirectory to
/// subdirectory: the Filter panel goes on applying, its days brought inside the period first.
struct DatesLibraryView: View {
    let source: CombinedLibrarySource
    let period: CapturePeriod
    var maps: PhotoMapModels?

    @Environment(LibraryFilterPanels.self) private var panels: LibraryFilterPanels?

    var body: some View {
        Group {
            if source.isLoaded {
                LibraryContentView(source: source, maps: maps)
            } else {
                ProgressView("Loading photos…")
            }
        }
        .environment(\.libraryTitle, period.title())
        // Between two periods the grid still lists the one left for a moment.
        .environment(\.listingIsCurrent, source.listedPeriod == period.dates())
        .task { await source.load() }
        .onChange(of: period, initial: true) { _, period in open(period) }
    }

    private func open(_ period: CapturePeriod) {
        let dates = period.dates()
        if let panels {
            let settings = panels.settings(for: source)
            let kept = settings.keepingDates(within: dates)
            if kept != settings {
                panels.set(kept, for: source)
            }
        }
        source.query.capturePeriod = dates
    }
}

#Preview {
    DatesLibraryView(source: CombinedLibrarySource(displayName: "Dates", members: [
        SampleLibrarySource(displayName: "A", idPrefix: "a"), SampleLibrarySource(displayName: "B", daysApart: 2, idPrefix: "b"),
    ]), period: .month(year: 2023, month: 11))
        .frame(width: 900, height: 600)
}
