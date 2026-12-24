import CoreGraphics
import Foundation
import LibraryKit
import Observation

/// A library of any size without PhotoKit: rows computed from their index, one image shared by
/// every photo. With 74,000 photos over 237 months it reproduced the slowness of the maintainer's
/// Photos library in the grid before (docs/PLAN.md), the cost of building a row from PhotoKit
/// aside: rows here cost next to nothing, so what is measured is the views.
@Observable
final class ScaleLibrarySource: LibrarySource {
    let displayName = "Scale"
    private(set) var assets: AssetCollection = .empty
    private(set) var timeline: DateTimeline?
    /// What the Photos library can do, adding files included: the grid then takes drops, and a view
    /// that takes them is not the same view as one that doesn't (see `LibraryContentView`).
    let capabilities: Set<LibraryCapability> = [.favorite, .rating, .flag, .keywords, .captureDate, .location, .deletion, .duplication, .adding, .editing]
    let queryCapabilities: Set<QueryCapability> = [.rating, .flag, .edited, .favorite, .captureDates, .search]
    var query = LibraryQuery.default {
        didSet {
            guard readsDatesLate else { return publish() }
            // Photos lists a new query off the main actor: the old listing stays a moment.
            listing?.cancel()
            listing = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(230))
                guard !Task.isCancelled else { return }
                self?.publish()
            }
        }
    }

    /// The query `assets` lists: behind `query` for a moment when the listing is published late.
    private var listedQuery = LibraryQuery.default
    var isApplyingQuery: Bool {
        listedQuery != query
    }

    @ObservationIgnored private var listing: Task<Void, Never>?
    /// The months of the first rows only, the rest pending for a moment, as the Photos library
    /// publishes them for a new listing (`PhotosTimeline.firstRows`).
    @ObservationIgnored var readsDatesLate = false
    @ObservationIgnored private var completion: Task<Void, Never>?

    /// Bumped by `publish()`; read by `asset(id:)`, as the Photos library's lookup registers a
    /// dependency on its own version.
    private var version = 0
    @ObservationIgnored let count: Int
    /// The photos left, by the index they were made with, newest first.
    @ObservationIgnored private var listed: [Int]
    @ObservationIgnored private let image: CGImage?
    @ObservationIgnored private let dates: [Date]
    @ObservationIgnored private let size: (width: Int, height: Int)

    /// `count` photos, newest first, over `months` months before now: spread evenly, or with
    /// `unevenMonths` in months of very different sizes, as a real library has them.
    init(count: Int, months: Int, unevenMonths: Bool = false, imageWidth: Int = 600, imageHeight: Int = 400) {
        self.count = count
        listed = Array(0 ..< count)
        size = (imageWidth, imageHeight)
        image = Self.makeImage(width: imageWidth, height: imageHeight)
        dates = unevenMonths ? Self.unevenDates(count: count, months: months) : Self.evenDates(count: count, months: months)
        publish()
    }

    /// What a change notification of the Photos library does when nothing it lists changed: a new
    /// collection over the same rows and the months built again.
    func publish() {
        version += 1
        if listedQuery != query {
            listedQuery = query
        }
        let ordered = list()
        completion?.cancel()
        guard readsDatesLate else {
            timeline = DateTimeline(dates: ordered)
            return
        }
        var first = DateTimeline.Builder()
        for date in ordered.prefix(1000) {
            first.append(date)
        }
        timeline = first.timeline(pendingUpTo: ordered.count)
        completion = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.timeline = DateTimeline(dates: ordered)
        }
    }

    /// Lists the photos left, in the order of the query; returns their dates in that order. The only
    /// filter it knows is the rating, which keeps one photo in ten, whatever is asked.
    private func list() -> [Date] {
        let kept = query.filters.rating == nil ? listed : listed.filter { $0.isMultiple(of: 10) }
        let rows = query.ascending ? Array(kept.reversed()) : kept
        let dates = dates
        let ordered = rows.map { dates[$0] }
        let size = size
        assets = AssetCollection(count: rows.count) { Self.makeAsset(rows[$0], date: ordered[$0], size: size) }
        return ordered
    }

    /// What deleting a photo of the Photos library does: the listing loses the row at once, and the
    /// months in place stay until the dates are read again, a second and a half later.
    func remove(listedRow row: Int) {
        listed.remove(at: query.ascending ? listed.count - 1 - row : row)
        version += 1
        let ordered = list()
        completion?.cancel()
        completion = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.timeline = DateTimeline(dates: ordered)
        }
    }

    private static func evenDates(count: Int, months: Int) -> [Date] {
        let step = Double(months) * 30.44 * 86400 / Double(max(count, 1))
        let now = Date.now.timeIntervalSince1970
        return (0 ..< count).map { Date(timeIntervalSince1970: now - Double($0) * step) }
    }

    /// Months of a handful to more than a thousand photos, the oldest third of them small, always
    /// the same from one run to the next: the grid estimates where a far row is from the rows it
    /// has measured, and even months make that estimate exact.
    private static func unevenDates(count: Int, months: Int) -> [Date] {
        let month = 30.44 * 86400
        let now = Date.now.timeIntervalSince1970
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        let weights = (0 ..< months).map { index in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let noise = Double(state >> 40) / Double(1 << 24)
            return pow(noise, 3) * (Double(index) > 0.6 * Double(months) ? 0.05 : 1) + 0.002
        }
        let total = weights.reduce(0, +)
        var dates: [Date] = []
        dates.reserveCapacity(count)
        for (index, weight) in weights.enumerated() {
            let size = max(Int((weight / total * Double(count)).rounded()), 1)
            for photo in 0 ..< size where dates.count < count {
                dates.append(Date(timeIntervalSince1970: now - (Double(index) + Double(photo) / Double(size)) * month))
            }
        }
        // What rounding left out goes to the oldest month.
        while dates.count < count {
            dates.append(Date(timeIntervalSince1970: now - Double(months) * month))
        }
        return dates
    }

    static func id(_ index: Int) -> LibraryAsset.ID {
        "scale-\(index)"
    }

    private static func makeAsset(_ index: Int, date: Date, size: (width: Int, height: Int)) -> LibraryAsset {
        LibraryAsset(id: id(index), pixelWidth: size.width, pixelHeight: size.height, creationDate: date, isFavorite: index % 11 == 0,
                     rating: index % 6, flag: index % 7 == 0 ? .picked : .none, keywords: [], modificationDate: date, hasEdit: false)
    }

    private func row(of id: LibraryAsset.ID) -> Int? {
        guard id.hasPrefix("scale-"), let row = Int(id.dropFirst(6)), (0 ..< count).contains(row) else { return nil }
        return row
    }

    func asset(id: LibraryAsset.ID) -> LibraryAsset? {
        _ = version
        return row(of: id).map { Self.makeAsset($0, date: dates[$0], size: size) }
    }

    /// The row a photo is listed at, the order of the query turned in.
    func index(of id: LibraryAsset.ID) -> Int? {
        guard let made = row(of: id) else { return nil }
        // Sorted: the photos keep their order when some are removed.
        var low = 0
        var high = listed.count
        while low < high {
            let middle = (low + high) / 2
            if listed[middle] < made {
                low = middle + 1
            } else {
                high = middle
            }
        }
        guard low < listed.count, listed[low] == made else { return nil }
        return query.ascending ? listed.count - 1 - low : low
    }

    func load() async {}

    func thumbnail(for _: LibraryAsset, pixelSize _: CGSize, fit _: ThumbnailFit) async -> CGImage? {
        image
    }

    func fullSizeImage(for _: LibraryAsset) async -> CGImage? {
        image
    }

    func setRating(_: Int, for _: LibraryAsset) async throws {}

    /// True: originals never come, as from iCloud on a poor connection.
    @ObservationIgnored var withholdsOriginals = false

    func editingInput(for _: LibraryAsset) async throws -> EditingInput {
        if withholdsOriginals {
            try await Task.sleep(for: .seconds(600))
        }
        return EditingInput(image: image)
    }

    func saveEdit(_: EditingOutput, for _: LibraryAsset) async throws {}

    /// A gradient with some texture, so filters have something to work on.
    private static func makeImage(width: Int, height: Int) -> CGImage? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        let colors = [CGColor(red: 0.9, green: 0.6, blue: 0.3, alpha: 1), CGColor(red: 0.1, green: 0.3, blue: 0.6, alpha: 1)]
        if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: CGFloat(height)), end: CGPoint(x: CGFloat(width), y: 0), options: [])
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
        let cell = max(width / 40, 4)
        for x in stride(from: 0, to: width, by: cell * 2) {
            for y in stride(from: 0, to: height, by: cell * 2) {
                context.fill(CGRect(x: x, y: y, width: cell, height: cell))
            }
        }
        return context.makeImage()
    }
}
