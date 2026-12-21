import Foundation
@testable import LibraryKit
import Testing

@MainActor
struct VideoListingTests {
    @Test func aLibraryListsItsVideosAmongItsPhotosAndCountsThem() {
        let source = SampleLibrarySource(count: 4)
        let ids = source.assets.map(\.id)
        #expect(source.videoCount == 0)

        source.makeVideo(ids[1], duration: 83)
        #expect(source.assets.map(\.id) == ids, "at its date, among the photos")
        #expect(source.assets[1].isVideo)
        #expect(source.assets[1].duration == 83)
        #expect(source.videoCount == 1)
    }

    @Test func theMediaFilterListsOneKindAlone() {
        let source = SampleLibrarySource(count: 4)
        let ids = source.assets.map(\.id)
        source.makeVideo(ids[1], duration: 5)
        source.makeVideo(ids[3], duration: 5)

        source.query.filters.mediaKind = .videos
        #expect(source.assets.map(\.id) == [ids[1], ids[3]])
        #expect(source.videoCount == 2)
        source.query.filters.mediaKind = .photos
        #expect(source.assets.map(\.id) == [ids[0], ids[2]])
        #expect(source.videoCount == 0)
    }

    @Test func thePanelAsksForTheKindOnlyWhileItsBoxIsChecked() throws {
        var settings = LibraryFilterSettings()
        #expect(settings.filters().mediaKind == nil)
        #expect(!settings.hasChoices)

        settings.filtersMediaKind = true
        #expect(settings.filters().mediaKind == .videos)
        #expect(settings.hasChoices)
        settings.mediaKind = .photos
        #expect(settings.filters().mediaKind == .photos)

        // Kept in a preset, and shown again by a panel opened on a library filtered so.
        let saved = try JSONDecoder().decode(LibraryFilterSettings.self, from: JSONEncoder().encode(settings))
        #expect(saved.filters().mediaKind == .photos)
        #expect(LibraryFilterSettings(showing: settings.filters()).filters().mediaKind == .photos)

        settings.isEnabled = false
        #expect(settings.filters().mediaKind == nil)
    }

    @Test func aPresetSavedBeforeTheFilterLeavesItUnchecked() throws {
        let saved = try JSONDecoder().decode(LibraryFilterSettings.self, from: Data(#"{"favoritesOnly": true}"#.utf8))
        #expect(saved.favoritesOnly)
        #expect(!saved.filtersMediaKind)
    }

    @Test func theCountsNameEachKindAndLeaveOutAnEmptyOne() {
        #expect(LibraryCounts.text(photos: 1204, videos: 37) == "1204 photos · 37 videos")
        #expect(LibraryCounts.text(photos: 1, videos: 1) == "1 photo · 1 video")
        #expect(LibraryCounts.text(photos: 12, videos: 0) == "12 photos")
        #expect(LibraryCounts.text(photos: 0, videos: 3) == "3 videos")
        #expect(LibraryCounts.text(photos: 0, videos: 0) == "0 photos")
        #expect(LibraryCounts.text(photos: 5, videos: 2, matching: true) == "5 matching photos · 2 matching videos")
    }

    @Test func commandsNameWhatTheyActOn() {
        let source = SampleLibrarySource(count: 4)
        let ids = source.assets.map(\.id)
        // No video in the library: nothing to look up.
        #expect(source.noun(of: [ids[0]]) == .photo)

        source.makeVideo(ids[1], duration: 5)
        #expect(source.noun(of: [ids[0]]) == .photo)
        #expect(source.noun(of: [ids[1]]) == .video)
        #expect(source.noun(of: [ids[0], ids[1]]) == .item)

        #expect(MediaNoun.video.command("Delete", count: 1) == "Delete Video")
        #expect(MediaNoun.video.command("Delete", count: 3) == "Delete 3 Videos")
        #expect(MediaNoun.item.command("Duplicate", count: 2) == "Duplicate 2 Items")
        #expect(MediaNoun.photo.command("Restore", count: 1) == "Restore Photo")
        #expect(MediaNoun.video.text(count: 1) == "video" && MediaNoun.item.text(count: 2) == "items")
    }

    @Test func aDurationReadsAsAClock() {
        #expect(VideoDuration.text(7.4) == "0:07")
        #expect(VideoDuration.text(83) == "1:23")
        #expect(VideoDuration.text(59.6) == "1:00")
        #expect(VideoDuration.text(3723) == "1:02:03")
        #expect(VideoDuration.text(-1) == "0:00")
    }
}
