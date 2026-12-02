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
    let capabilities: Set<LibraryCapability> = [.rating, .flag, .keywords, .captureDate, .location, .deletion, .duplication, .editing]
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

    @ObservationIgnored private var listing: Task<Void, Never>?
    /// The months of the first rows only, the rest pending for a moment, as the Photos library
    /// publishes them for a new listing (`PhotosTimeline.firstRows`).
    @ObservationIgnored var readsDatesLate = false
    @ObservationIgnored private var completion: Task<Void, Never>?

    /// Bumped by `publish()`; read by `asset(id:)`, as the Photos library's lookup registers a
    /// dependency on its own version.
    private var version = 0
    @ObservationIgnored let count: Int
    @ObservationIgnored private let image: CGImage?
    @ObservationIgnored private let dates: [Date]
    @ObservationIgnored private let size: (width: Int, height: Int)

    /// `count` photos, newest first, spread evenly over `months` months before now.
    init(count: Int, months: Int, imageWidth: Int = 600, imageHeight: Int = 400) {
        self.count = count
        size = (imageWidth, imageHeight)
        image = Self.makeImage(width: imageWidth, height: imageHeight)
        let step = Double(months) * 30.44 * 86400 / Double(max(count, 1))
        let now = Date.now.timeIntervalSince1970
        dates = (0 ..< count).map { Date(timeIntervalSince1970: now - Double($0) * step) }
        publish()
    }

    /// What a change notification of the Photos library does when nothing it lists changed: a new
    /// collection over the same rows and the months built again.
    func publish() {
        version += 1
        let ordered = query.ascending ? Array(dates.reversed()) : dates
        let count = count
        let ascending = query.ascending
        let size = size
        assets = AssetCollection(count: count) { Self.makeAsset(ascending ? count - 1 - $0 : $0, date: ordered[$0], size: size) }
        completion?.cancel()
        guard readsDatesLate else {
            timeline = DateTimeline(dates: ordered)
            return
        }
        var first = DateTimeline.Builder()
        for date in ordered.prefix(1000) {
            first.append(date)
        }
        timeline = first.timeline(pendingUpTo: count)
        completion = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1500))
            guard !Task.isCancelled else { return }
            self?.timeline = DateTimeline(dates: ordered)
        }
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
        row(of: id).map { query.ascending ? count - 1 - $0 : $0 }
    }

    func load() async {}

    func thumbnail(for _: LibraryAsset, pixelSize _: CGSize, fit _: ThumbnailFit) async -> CGImage? {
        image
    }

    func fullSizeImage(for _: LibraryAsset) async -> CGImage? {
        image
    }

    func setRating(_: Int, for _: LibraryAsset) async throws {}

    func editingInput(for _: LibraryAsset) async throws -> EditingInput {
        EditingInput(image: image)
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
