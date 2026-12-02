import Foundation

/// A year or a month of capture dates, as Dates lists them in the sidebar: what a period opened
/// there shows, from every library at once (`LibraryCatalog.byDate`).
///
/// Years and months of the Gregorian calendar in the Mac's time zone (`calendar`), whatever
/// calendar the system shows: a year number only names one year there (a Japanese one starts
/// again with each era).
public nonisolated enum CapturePeriod: Hashable, Codable, Sendable {
    case year(Int)
    /// `month` from 1 (January) to 12.
    case month(year: Int, month: Int)

    /// The calendar periods are counted in.
    public static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        calendar.locale = .current
        return calendar
    }

    public var year: Int {
        switch self {
        case let .year(year), let .month(year, _): year
        }
    }

    /// The moments the period covers: from its first instant, to the first of the next one excluded.
    public func dates(in calendar: Calendar = Self.calendar) -> Range<Date> {
        let (components, unit): (DateComponents, Calendar.Component) = switch self {
        case let .year(year): (DateComponents(year: year, month: 1, day: 1), .year)
        case let .month(year, month): (DateComponents(year: year, month: month, day: 1), .month)
        }
        guard let start = calendar.date(from: components) else { return Date.distantPast ..< Date.distantPast }
        let end = calendar.date(byAdding: unit, value: 1, to: start) ?? start
        return start ..< end
    }

    /// "2017", "June 2017".
    public func title(in calendar: Calendar = Self.calendar) -> String {
        switch self {
        case let .year(year): String(year)
        case let .month(year, month): "\(Self.monthName(month, in: calendar)) \(year)"
        }
    }

    /// "June": a month's name as it stands alone, under its year.
    public static func monthName(_ month: Int, in calendar: Calendar = Self.calendar) -> String {
        let names = calendar.standaloneMonthSymbols
        return names.indices.contains(month - 1) ? names[month - 1] : String(month)
    }
}

/// A year that holds photos, with its months that do, both newest first: one row of Dates and the
/// rows under it.
public nonisolated struct CaptureYear: Hashable, Sendable, Identifiable {
    public let year: Int
    /// From 1 (January) to 12, the latest first.
    public let months: [Int]

    public var id: Int {
        year
    }

    public init(year: Int, months: [Int]) {
        self.year = year
        self.months = months
    }
}

/// Counts photos by month of capture, for the years of Dates.
///
/// The calendar is only asked when a date falls outside the month of the one before: dates come
/// sorted from the catalog, so it is asked about once a month, not once a photo.
nonisolated struct CaptureMonthTally {
    private let calendar: Calendar
    /// Photos per month, keyed by `year * 100 + month`.
    private(set) var counts: [Int: Int] = [:]
    private var current: (dates: Range<Date>, key: Int)?

    init(calendar: Calendar) {
        self.calendar = calendar
    }

    mutating func add(_ date: Date, count: Int = 1) {
        let key = key(of: date)
        counts[key, default: 0] += count
    }

    private mutating func key(of date: Date) -> Int {
        if let current, current.dates.contains(date) {
            return current.key
        }
        let components = calendar.dateComponents([.year, .month], from: date)
        let key = (components.year ?? 0) * 100 + (components.month ?? 1)
        if let month = calendar.dateInterval(of: .month, for: date) {
            current = (month.start ..< month.end, key)
        }
        return key
    }

    /// The years and months holding at least one photo, newest first.
    var years: [CaptureYear] {
        let byYear = Dictionary(grouping: counts.filter { $0.value > 0 }.keys) { $0 / 100 }
        return byYear.keys.sorted(by: >).map { year in
            CaptureYear(year: year, months: byYear[year, default: []].map { $0 % 100 }.sorted(by: >))
        }
    }
}
