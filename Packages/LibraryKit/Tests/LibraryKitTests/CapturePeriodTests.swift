import Foundation
@testable import LibraryKit
import Testing

/// The periods of Dates, the years and months it lists, and the photos a period shows.
@MainActor
struct CapturePeriodTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Paris")!
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    // MARK: - Periods

    @Test func aPeriodCoversItsYearOrItsMonthInTheMacsTimeZone() {
        #expect(CapturePeriod.year(2017).dates(in: calendar) == day(2017, 1, 1) ..< day(2018, 1, 1))
        #expect(CapturePeriod.month(year: 2017, month: 6).dates(in: calendar) == day(2017, 6, 1) ..< day(2017, 7, 1))
        #expect(CapturePeriod.month(year: 2017, month: 12).dates(in: calendar) == day(2017, 12, 1) ..< day(2018, 1, 1))
        #expect(CapturePeriod.month(year: 2017, month: 6).title(in: calendar) == "June 2017")
        #expect(CapturePeriod.year(2017).title(in: calendar) == "2017")
    }

    @Test func aPeriodIsRememberedAndAlwaysThere() throws {
        let selection = LibrarySelection.capturePeriod(.month(year: 2017, month: 6))
        let data = try JSONEncoder().encode(selection)
        #expect(try JSONDecoder().decode(LibrarySelection.self, from: data) == selection)
        #expect(selection.isRemembered)
    }

    @Test func monthsAreCountedOnceEachNewestFirst() {
        var tally = CaptureMonthTally(calendar: calendar)
        // The last evening of May in Paris is already June in UTC: the calendar's time zone decides.
        for date in [day(2016, 3, 2), day(2017, 5, 31, hour: 23), day(2017, 6, 1), day(2017, 6, 30), day(2017, 1, 15)] {
            tally.add(date)
        }
        #expect(tally.years == [CaptureYear(year: 2017, months: [6, 5, 1]), CaptureYear(year: 2016, months: [3])])

        // A month whose photos are all taken away is gone, and its year with it.
        tally.add(day(2016, 3, 2), count: -1)
        #expect(tally.years == [CaptureYear(year: 2017, months: [6, 5, 1])])
    }

    // MARK: - The catalog

    @Test func theYearsComeFromTheFoldersAndThePhotosIndexAsTheListingsDateThem() async throws {
        let store = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data(), displayName: "Trips")
        try await store.save(folder)
        func item(_ path: String, _ date: Date?, isRAW: Bool = false) -> CatalogItem {
            var item = CatalogItem(folderID: folder.id, relativePath: path, fileType: "public.jpeg", fileSize: 1, contentModified: day(2026, 1, 1), isRAW: isRAW)
            item.captureDate = date
            return item
        }
        var corrected = item("corrected.jpg", day(2010, 2, 1))
        corrected.captureDateOverride = day(2012, 8, 10)
        var raw = item("pair.raf", day(2015, 4, 1), isRAW: true)
        var twin = item("pair.jpg", day(2014, 4, 1))
        twin.pairedItemID = raw.id
        raw.pairedItemID = twin.id
        var missing = item("missing.jpg", day(2011, 1, 1))
        missing.isMissing = true
        try await store.save([corrected, raw, twin, missing, item("undated.jpg", nil)])

        let index = PhotosIndexStore(catalog: store)
        try await index.save([
            PhotosAssetEntry(id: "p1", fileName: "IMG_1.HEIC", captureDate: day(2015, 4, 20), isRAW: false),
            PhotosAssetEntry(id: "p2", fileName: "IMG_2.HEIC", captureDate: day(2020, 12, 31, hour: 23), isRAW: false),
            PhotosAssetEntry(id: "deleted", fileName: "IMG_3.HEIC", captureDate: day(2019, 7, 1), isRAW: false),
        ])

        let calendar = calendar
        let years = try await store.writer.read { db in
            try CatalogStore.captureYears(db, leavingOutPhotos: ["deleted"], calendar: calendar)
        }
        // The corrected date and not the header's; the RAW but not its JPEG twin; no missing file,
        // no photo without a date, no photo deleted in Qaama.
        #expect(years == [CaptureYear(year: 2020, months: [12]), CaptureYear(year: 2015, months: [4]), CaptureYear(year: 2012, months: [8])])
    }

    @Test func theListFollowsTheCatalogAndThePhotosDeletedInQaama() async throws {
        let store = try CatalogStore.inMemory()
        let index = PhotosIndexStore(catalog: store)
        try await index.save([
            PhotosAssetEntry(id: "p1", fileName: "IMG_1.HEIC", captureDate: day(2015, 4, 20), isRAW: false),
            PhotosAssetEntry(id: "p2", fileName: "IMG_2.HEIC", captureDate: day(2019, 7, 1), isRAW: false),
        ])
        let trash = PhotosTrash()
        let list = CaptureYearList(store: store, trash: trash, calendar: calendar)
        list.start()
        await waitUntil { list.years.count == 2 }
        #expect(list.isLoaded && list.years.map(\.year) == [2019, 2015])

        trash.trash(["p2"], undoManager: nil)
        await waitUntil { list.years.count == 1 }
        #expect(list.years == [CaptureYear(year: 2015, months: [4])])

        try await index.save([PhotosAssetEntry(id: "p3", fileName: "IMG_3.HEIC", captureDate: day(2016, 9, 9), isRAW: false)])
        await waitUntil { list.years.count == 2 }
        #expect(list.years == [CaptureYear(year: 2016, months: [9]), CaptureYear(year: 2015, months: [4])])
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: - What a period shows

    /// "a" shoots a photo a day from the 14th of November 2023 backwards (22:13 UTC), "b" one every
    /// other day at the same hour.
    private func makeLibrary() async -> (CombinedLibrarySource, SampleLibrarySource) {
        let a = SampleLibrarySource(displayName: "A", count: 4, idPrefix: "a")
        let b = SampleLibrarySource(displayName: "B", count: 3, daysApart: 2, idPrefix: "b")
        let library = CombinedLibrarySource(displayName: "Dates", members: [a, b])
        await library.load()
        return (library, a)
    }

    private func utc(_ day: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: 2023, month: 11, day: day))!
    }

    @Test func aPeriodListsThePhotosOfEveryMemberTakenInIt() async {
        let (library, a) = await makeLibrary()
        #expect(library.assets.isEmpty && library.listedPeriod == nil)

        library.query.capturePeriod = utc(12) ..< utc(14)
        await library.waitUntilWoven()
        #expect(library.assets.map(\.id) == ["a-1", "a-2", "b-1"])
        #expect(library.listedPeriod == utc(12) ..< utc(14))
        // The members are asked dates; the period itself stays the combined library's.
        #expect(a.query.filters.captureDates == utc(12) ..< utc(14) && a.query.capturePeriod == nil)

        // The Filter panel's dates narrow the period, and clearing the filters keeps it.
        library.query.filters.captureDates = utc(13) ..< utc(30)
        await library.waitUntilWoven()
        #expect(library.assets.map(\.id) == ["a-1"])
        library.query.filters.captureDates = utc(1) ..< utc(5)
        await library.waitUntilWoven()
        #expect(library.assets.isEmpty)
        library.query = library.query.clearingFilters
        await library.waitUntilWoven()
        #expect(library.assets.map(\.id) == ["a-1", "a-2", "b-1"])

        // Without a period, nothing is listed again.
        library.query.capturePeriod = nil
        await library.waitUntilWoven()
        #expect(library.assets.isEmpty && library.listedPeriod == nil && a.query.filters.captureDates == nil)
    }

    // MARK: - The Filter panel inside a period

    @Test func theFiltersDaysAreKeptInsideThePeriod() {
        var settings = LibraryFilterSettings(now: day(2026, 12, 2), calendar: calendar)
        let year2017 = CapturePeriod.year(2017).dates(in: calendar)

        // Days far from the period become the whole period.
        var kept = settings.keepingDates(within: year2017, calendar: calendar)
        #expect(kept.firstDay == day(2017, 1, 1) && kept.lastDay == day(2017, 12, 31))

        // Days that overlap it are cut to it; days inside it stay as they are.
        settings.firstDay = day(2016, 11, 5)
        settings.lastDay = day(2017, 3, 10, hour: 12)
        kept = settings.keepingDates(within: year2017, calendar: calendar)
        #expect(kept.firstDay == day(2017, 1, 1) && kept.lastDay == day(2017, 3, 10, hour: 12))
        settings.firstDay = day(2017, 6, 10)
        settings.lastDay = day(2017, 6, 20)
        #expect(settings.keepingDates(within: year2017, calendar: calendar) == settings)

        // A span ending today isn't touched.
        settings.relativeDates = RelativeDateSpan(30, .days)
        #expect(settings.keepingDates(within: year2017, calendar: calendar).relativeDates == RelativeDateSpan(30, .days))
    }
}
