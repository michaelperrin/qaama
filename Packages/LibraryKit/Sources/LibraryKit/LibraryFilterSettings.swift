import Foundation
import ImageIOKit
import Observation

/// What the Filter panel of a library shows: a checkbox per filter, the value each one keeps while
/// unchecked, and the panel's switch. `filters(now:calendar:)` is what the library is then asked.
///
/// Apart from `LibraryFilters`, which only says what applies: a filter switched off for a moment
/// keeps its stars, its dates and its place here. Codable to be saved as a preset (`FilterPreset`).
public nonisolated struct LibraryFilterSettings: Hashable, Codable, Sendable {
    /// The radii the panel offers, in meters: from a building and its street to a country. Not
    /// less: a phone places a photo to some ten meters at best.
    public static let radiusRange: ClosedRange<Double> = 50 ... 1_000_000

    /// The panel's switch: off, the choices below are kept but none applies.
    public var isEnabled = true
    public var favoritesOnly = false
    /// The Edits box. Named as when it only listed edited photos, so presets saved then still read.
    public var editedOnly = false
    /// Which photos the Edits box lists; nil, as in presets saved before the choice, is the edited ones.
    public var edits: EditsFilter?
    public var filtersFileTypes = false
    /// Which kinds of file the File Type box lists; none asks nothing.
    public var fileTypes: Set<PhotoFileType> = [.raw]
    public var filtersRating = false
    public var rating = RatingFilter(.atLeast, 3)
    public var filtersFlag = false
    public var flag = FlagFilter.picked
    public var filtersDates = false
    /// The first and last days listed: any moment of each, in the user's calendar.
    public var firstDay: Date
    public var lastDay: Date
    /// The dates as a span of time ending today, which moves on with the days; nil for the two
    /// days above. Optional, so presets saved before it existed still read.
    public var relativeDates: RelativeDateSpan?
    public var filtersPlace = false
    /// The center of the place; nil until one is picked, and the filter then asks nothing.
    public var place: GeoCoordinate?
    /// What the place was found under, to show in the panel; empty for a point picked on the map.
    public var placeName = ""
    /// In meters.
    public var radius = 25000.0
    public var filtersCameras = false
    /// The camera models listed; none asks nothing.
    public var cameras: Set<String> = []
    public var filtersLenses = false
    public var lenses: Set<String> = []
    public var filtersAperture = false
    /// Two values of `ExposureScale.aperture`, the whole scale at first.
    public var aperture = ExposureScale.aperture.full
    public var filtersShutterSpeed = false
    public var shutterSpeed = ExposureScale.shutterSpeed.full
    public var filtersISO = false
    public var iso = ExposureScale.iso.full
    public var filtersPixelSize = false
    public var pixelSizeMeasure = PixelSizeFilter.Measure.longEdge
    public var pixelSizeComparison = PixelSizeFilter.Comparison.atLeast
    /// The edge asked for, in pixels, and the pixel count, in millions: each kept while the other measure shows.
    public var edgeLength = 2000.0
    public var megapixels = 12.0
    public var filtersOrientation = false
    public var orientation = OrientationFilter.landscape
    public var filtersMediaKind = false
    /// Which kind the Media box lists; the videos at first, the fewer of the two.
    public var mediaKind = MediaKind.videos

    /// The edges and pixel counts the panel takes: below are icons, beyond is more than any camera makes.
    public static let edgeLengthRange: ClosedRange<Double> = 1 ... 100_000
    public static let megapixelsRange: ClosedRange<Double> = 0.1 ... 1000

    /// Nothing checked; the dates start as the year ending at `now`.
    public init(now: Date = .now, calendar: Calendar = .current) {
        lastDay = now
        firstDay = calendar.date(byAdding: .year, value: -1, to: now) ?? now
    }

    private enum LegacyKeys: String, CodingKey {
        /// The RAW box, before the File Type one.
        case rawOnly
    }

    /// Reads presets saved before a filter existed: what they don't say is left unchecked.
    public init(from decoder: any Decoder) throws {
        self.init()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, into value: inout Value) throws {
            if let read = try container.decodeIfPresent(Value.self, forKey: key) {
                value = read
            }
        }
        try read(.isEnabled, into: &isEnabled)
        try read(.favoritesOnly, into: &favoritesOnly)
        try read(.editedOnly, into: &editedOnly)
        edits = try container.decodeIfPresent(EditsFilter.self, forKey: .edits)
        try read(.filtersFileTypes, into: &filtersFileTypes)
        try read(.fileTypes, into: &fileTypes)
        if try decoder.container(keyedBy: LegacyKeys.self).decodeIfPresent(Bool.self, forKey: .rawOnly) == true {
            filtersFileTypes = true
            fileTypes = [.raw]
        }
        try read(.filtersRating, into: &filtersRating)
        try read(.rating, into: &rating)
        try read(.filtersFlag, into: &filtersFlag)
        try read(.flag, into: &flag)
        try read(.filtersDates, into: &filtersDates)
        try read(.firstDay, into: &firstDay)
        try read(.lastDay, into: &lastDay)
        relativeDates = try container.decodeIfPresent(RelativeDateSpan.self, forKey: .relativeDates)
        try read(.filtersPlace, into: &filtersPlace)
        place = try container.decodeIfPresent(GeoCoordinate.self, forKey: .place)
        try read(.placeName, into: &placeName)
        try read(.radius, into: &radius)
        try read(.filtersCameras, into: &filtersCameras)
        try read(.cameras, into: &cameras)
        try read(.filtersLenses, into: &filtersLenses)
        try read(.lenses, into: &lenses)
        try read(.filtersAperture, into: &filtersAperture)
        try read(.aperture, into: &aperture)
        try read(.filtersShutterSpeed, into: &filtersShutterSpeed)
        try read(.shutterSpeed, into: &shutterSpeed)
        try read(.filtersISO, into: &filtersISO)
        try read(.iso, into: &iso)
        try read(.filtersPixelSize, into: &filtersPixelSize)
        try read(.pixelSizeMeasure, into: &pixelSizeMeasure)
        try read(.pixelSizeComparison, into: &pixelSizeComparison)
        try read(.edgeLength, into: &edgeLength)
        try read(.megapixels, into: &megapixels)
        try read(.filtersOrientation, into: &filtersOrientation)
        try read(.orientation, into: &orientation)
        try read(.filtersMediaKind, into: &filtersMediaKind)
        try read(.mediaKind, into: &mediaKind)
    }

    /// The settings that show these filters, as a panel opened on a library filtered elsewhere.
    public init(showing filters: LibraryFilters, now: Date = .now, calendar: Calendar = .current) {
        self.init(now: now, calendar: calendar)
        favoritesOnly = filters.favoritesOnly
        editedOnly = filters.edits != nil
        edits = filters.edits
        if let fileTypes = filters.fileTypes {
            filtersFileTypes = true
            self.fileTypes = fileTypes
        }
        if let rating = filters.rating {
            filtersRating = true
            self.rating = rating
        }
        if let flag = filters.flag {
            filtersFlag = true
            self.flag = flag
        }
        if let dates = filters.captureDates {
            filtersDates = true
            firstDay = dates.lowerBound
            // The upper bound is the start of the day after the last one.
            lastDay = max(dates.lowerBound, dates.upperBound.addingTimeInterval(-1))
        }
        if let place = filters.place {
            filtersPlace = true
            self.place = place.center
            radius = place.radius
        }
        if let cameras = filters.cameras {
            filtersCameras = true
            self.cameras = cameras
        }
        if let lenses = filters.lenses {
            filtersLenses = true
            self.lenses = lenses
        }
        if let range = filters.aperture {
            filtersAperture = true
            aperture = ExposureScale.aperture.chosen(for: range)
        }
        if let range = filters.shutterSpeed {
            filtersShutterSpeed = true
            shutterSpeed = ExposureScale.shutterSpeed.chosen(for: range)
        }
        if let range = filters.iso {
            filtersISO = true
            iso = ExposureScale.iso.chosen(for: range)
        }
        if let kind = filters.mediaKind {
            filtersMediaKind = true
            mediaKind = kind
        }
        if let size = filters.pixelSize {
            filtersPixelSize = true
            pixelSizeMeasure = size.measure
            pixelSizeComparison = size.comparison
            if size.measure == .megapixels {
                megapixels = size.value
            } else {
                edgeLength = size.value
            }
        }
        if let orientation = filters.orientation {
            filtersOrientation = true
            self.orientation = orientation
        }
    }

    /// What the Size box asks, checked or not: the value of its measure, within what the panel takes.
    public var pixelSize: PixelSizeFilter {
        let (value, range) = pixelSizeMeasure == .megapixels ? (megapixels, Self.megapixelsRange) : (edgeLength, Self.edgeLengthRange)
        return PixelSizeFilter(pixelSizeMeasure, pixelSizeComparison, min(max(value, range.lowerBound), range.upperBound))
    }

    /// The same settings with the two days inside `period` (a period opened under Dates, which the
    /// panel's dates can only narrow): days that overlap it are cut to it, days that miss it
    /// entirely become the whole period. A span of time ending today is left as it is.
    public func keepingDates(within period: Range<Date>, calendar: Calendar = .current) -> LibraryFilterSettings {
        guard !period.isEmpty else { return self }
        let first = calendar.startOfDay(for: period.lowerBound)
        let last = calendar.startOfDay(for: period.upperBound.addingTimeInterval(-1))
        let from = calendar.startOfDay(for: min(firstDay, lastDay))
        let to = calendar.startOfDay(for: max(firstDay, lastDay))
        var kept = self
        if to < first || from > last {
            kept.firstDay = first
            kept.lastDay = last
        } else {
            kept.firstDay = from < first ? first : min(firstDay, lastDay)
            kept.lastDay = to > last ? last : max(firstDay, lastDay)
        }
        return kept
    }

    /// True when a box is checked: there is something to reset.
    public var hasChoices: Bool {
        favoritesOnly || editedOnly || filtersFileTypes || filtersRating || filtersFlag || filtersDates || filtersPlace
            || filtersCameras || filtersLenses || filtersAperture || filtersShutterSpeed || filtersISO || filtersPixelSize
            || filtersOrientation
            || filtersMediaKind
    }

    /// True when both ask a library the same thing, today and tomorrow: the same filters, and dates
    /// that move on with the days in both or in neither. Values waiting behind an unchecked box
    /// don't count.
    public func asksTheSame(as other: LibraryFilterSettings, now: Date = .now, calendar: Calendar = .current) -> Bool {
        filters(now: now, calendar: calendar) == other.filters(now: now, calendar: calendar) && movingDates == other.movingDates
    }

    /// The span the dates asked follow, when they do.
    private var movingDates: RelativeDateSpan? {
        isEnabled && filtersDates ? relativeDates : nil
    }

    /// What the library is asked: the checked filters while the panel's switch is on. Days are the
    /// calendar's, the last one included whole; dates entered the wrong way round are swapped. A
    /// span of time ends with the day of `now`.
    public func filters(now: Date = .now, calendar: Calendar = .current) -> LibraryFilters {
        var filters = LibraryFilters()
        guard isEnabled else { return filters }
        filters.favoritesOnly = favoritesOnly
        if editedOnly {
            filters.edits = edits ?? .edited
        }
        if filtersFileTypes, !fileTypes.isEmpty {
            filters.fileTypes = fileTypes
        }
        if filtersRating {
            filters.rating = rating
        }
        if filtersFlag {
            filters.flag = flag
        }
        if filtersDates, let relativeDates {
            filters.captureDates = relativeDates.dates(endingOn: now, calendar: calendar)
        } else if filtersDates {
            let start = calendar.startOfDay(for: min(firstDay, lastDay))
            let lastStart = calendar.startOfDay(for: max(firstDay, lastDay))
            let end = calendar.date(byAdding: .day, value: 1, to: lastStart) ?? lastStart.addingTimeInterval(86400)
            filters.captureDates = start ..< end
        }
        if filtersPlace, let place {
            let radius = min(max(radius, Self.radiusRange.lowerBound), Self.radiusRange.upperBound)
            filters.place = PlaceFilter(center: place, radius: radius)
        }
        if filtersCameras, !cameras.isEmpty {
            filters.cameras = cameras
        }
        if filtersLenses, !lenses.isEmpty {
            filters.lenses = lenses
        }
        if filtersAperture {
            filters.aperture = ExposureScale.aperture.accepted(aperture)
        }
        if filtersShutterSpeed {
            filters.shutterSpeed = ExposureScale.shutterSpeed.accepted(shutterSpeed)
        }
        if filtersISO {
            filters.iso = ExposureScale.iso.accepted(iso)
        }
        if filtersPixelSize {
            filters.pixelSize = pixelSize
        }
        if filtersOrientation {
            filters.orientation = orientation
        }
        if filtersMediaKind {
            filters.mediaKind = mediaKind
        }
        return filters
    }
}

/// A length of time counted back from today: "the last 30 days", "the last 2 years".
public nonisolated struct RelativeDateSpan: Hashable, Codable, Sendable {
    public enum Unit: String, CaseIterable, Codable, Sendable {
        case days
        case weeks
        case months
        case years
    }

    /// The amounts the panel offers.
    public static let amountRange = 1 ... 999

    public var amount: Int
    public var unit: Unit

    public init(_ amount: Int, _ unit: Unit) {
        self.amount = amount
        self.unit = unit
    }

    /// The dates the span covers on the day of `now`: from the same day that long ago (January 19
    /// for a month back from February 19) to the end of today, whole days of the calendar.
    public func dates(endingOn now: Date, calendar: Calendar = .current) -> Range<Date> {
        let amount = min(max(amount, Self.amountRange.lowerBound), Self.amountRange.upperBound)
        let component: Calendar.Component = switch unit {
        case .days: .day
        case .weeks: .weekOfYear
        case .months: .month
        case .years: .year
        }
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: component, value: -amount, to: today).map(calendar.startOfDay) ?? today
        let end = calendar.date(byAdding: .day, value: 1, to: today) ?? today.addingTimeInterval(86400)
        return start ..< end
    }
}

/// What the user chose to hide of a library: the settings of its Filter panel, those waiting behind
/// an unchecked box included, the search, the group picked on its map, and the JPEG twins.
public nonisolated struct ListingNarrowing: Equatable, Sendable {
    public var settings: LibraryFilterSettings
    public var searchText = ""
    public var onlyAssetIDs: Set<LibraryAsset.ID>?
    public var includesPairedJPEGs = false
}

/// The Filter panels' settings, one per library, for as long as the library lives: the panel of a
/// library comes back as it was left, unchecked values and switch included, in every window.
///
/// The library's query stays the truth of what applies: settings that no longer say what was asked
/// of it (filters set by other means) give way to settings read from it. Dates that follow the
/// days ("the last 30 days") are asked again when the day changes.
@Observable
public final class LibraryFilterPanels {
    private struct Entry {
        weak var source: (any LibrarySource)?
        var settings: LibraryFilterSettings
        /// What the settings asked of the library when they were set.
        var asked: LibraryFilters
    }

    private var entries: [ObjectIdentifier: Entry] = [:]
    @ObservationIgnored private let calendar: Calendar
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var dayChanges: Task<Void, Never>?

    /// `now` tells the time, for tests to move it.
    public init(calendar: Calendar = .current, now: @escaping () -> Date = { Date() }) {
        self.calendar = calendar
        self.now = now
        // The system says when the day changes, at midnight or on waking from sleep after it.
        let changes = NotificationCenter.default.notifications(named: .NSCalendarDayChanged).map { _ in () }
        dayChanges = Task { [weak self] in
            for await _ in changes {
                self?.dayChanged()
            }
        }
    }

    isolated deinit {
        dayChanges?.cancel()
    }

    public func settings(for source: any LibrarySource) -> LibraryFilterSettings {
        // The identifier of a library that is gone may be given to another one.
        if let entry = entries[ObjectIdentifier(source)], entry.source === source, entry.asked == source.query.filters {
            return entry.settings
        }
        return LibraryFilterSettings(showing: source.query.filters, now: now(), calendar: calendar)
    }

    /// Keeps the settings and asks the library for what they say, when that changed.
    public func set(_ settings: LibraryFilterSettings, for source: any LibrarySource) {
        entries = entries.filter { $0.value.source != nil }
        let filters = settings.filters(now: now(), calendar: calendar)
        entries[ObjectIdentifier(source)] = Entry(source: source, settings: settings, asked: filters)
        if source.query.filters != filters {
            source.query.filters = filters
        }
    }

    /// What narrows the listing of a library now, to put it back later (`narrow(_:as:)`).
    public func narrowing(of source: any LibrarySource) -> ListingNarrowing {
        ListingNarrowing(settings: settings(for: source), searchText: source.query.searchText, onlyAssetIDs: source.query.onlyAssetIDs,
                         includesPairedJPEGs: source.query.includesPairedJPEGs)
    }

    /// Narrows a library as it once was, in one change of its query: one listing, not one per part.
    public func narrow(_ source: any LibrarySource, as narrowing: ListingNarrowing) {
        var query = source.query
        query.filters = narrowing.settings.filters(now: now(), calendar: calendar)
        query.searchText = narrowing.searchText
        query.onlyAssetIDs = narrowing.onlyAssetIDs
        query.includesPairedJPEGs = narrowing.includesPairedJPEGs
        if source.query != query {
            source.query = query
        }
        set(narrowing.settings, for: source)
    }

    /// Lifts what narrows a library: every photo it holds is listed. Its filters are switched off
    /// with the panel's switch, not unchecked, so one click brings them back.
    /// `showingPairedJPEGs` lists the JPEG twins too, for a photo that is one; it never hides them.
    public func showWhole(_ source: any LibrarySource, showingPairedJPEGs: Bool = false) {
        var whole = narrowing(of: source)
        if !source.query.filters.isEmpty {
            whole.settings.isEnabled = false
        }
        whole.searchText = ""
        whole.onlyAssetIDs = nil
        whole.includesPairedJPEGs = whole.includesPairedJPEGs || showingPairedJPEGs
        narrow(source, as: whole)
    }

    /// Asks again the libraries whose settings say something else today than when they were set:
    /// those with dates that follow the days. Libraries filtered by other means since are left alone.
    func dayChanged() {
        for entry in entries.values {
            guard let source = entry.source, entry.asked == source.query.filters,
                  entry.settings.filters(now: now(), calendar: calendar) != entry.asked else { continue }
            set(entry.settings, for: source)
        }
    }
}
