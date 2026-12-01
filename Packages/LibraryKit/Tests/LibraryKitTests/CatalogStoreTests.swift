import Foundation
@testable import LibraryKit
import Testing

struct CatalogStoreTests {
    private func makeStore() throws -> (CatalogStore, CatalogFolder) {
        let store = try CatalogStore.inMemory()
        let folder = CatalogFolder(bookmark: Data([1, 2, 3]), displayName: "Lapland")
        return (store, folder)
    }

    private func item(in folder: CatalogFolder, path: String, captureDate: Date? = nil, fileIdentifier: Data? = nil) -> CatalogItem {
        var item = CatalogItem(folderID: folder.id, relativePath: path, fileType: "public.jpeg", fileSize: 1234,
                               contentModified: Date(timeIntervalSince1970: 1000), fileIdentifier: fileIdentifier)
        item.captureDate = captureDate
        return item
    }

    @Test func savesAndListsFoldersAndItems() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        try await store.save([
            item(in: folder, path: "old.jpg", captureDate: Date(timeIntervalSince1970: 100)),
            item(in: folder, path: "new.jpg", captureDate: Date(timeIntervalSince1970: 200)),
            item(in: folder, path: "undated.jpg"),
        ])

        let folders = try await store.folders()
        #expect(folders.map(\.displayName) == ["Lapland"])

        let items = try await store.items(inFolder: folder.id)
        #expect(items.map(\.fileName) == ["new.jpg", "old.jpg", "undated.jpg"])
        #expect(items.allSatisfy { $0.needsMetadata })
    }

    @Test func sortingByCaptureDateFollowsTheUsersCorrections() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        var corrected = item(in: folder, path: "clock-was-wrong.jpg", captureDate: Date(timeIntervalSince1970: 100))
        corrected.captureDateOverride = Date(timeIntervalSince1970: 300)
        try await store.save([
            corrected,
            item(in: folder, path: "middle.jpg", captureDate: Date(timeIntervalSince1970: 200)),
            item(in: folder, path: "undated.jpg"),
        ])

        var query = LibraryQuery()
        query.sort = .captureDate
        query.ascending = false
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.relativePath) == ["clock-was-wrong.jpg", "middle.jpg", "undated.jpg"])
        query.ascending = true
        #expect(try await store.items(inFolder: folder.id, query: query).map(\.relativePath) == ["middle.jpg", "clock-was-wrong.jpg", "undated.jpg"])
    }

    @Test func findsItemsByPathIdentifierAndFingerprint() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        var saved = item(in: folder, path: "Trip/DSCF0001.RAF", fileIdentifier: Data([9, 9]))
        saved.fingerprint = "abc"
        try await store.save(saved)

        #expect(try await store.item(inFolder: folder.id, relativePath: "Trip/DSCF0001.RAF")?.id == saved.id)
        #expect(try await store.item(fileIdentifier: Data([9, 9]))?.id == saved.id)
        #expect(try await store.item(fingerprint: "abc")?.id == saved.id)
        #expect(try await store.item(inFolder: folder.id, relativePath: "nope") == nil)
    }

    @Test func marksTheItemsAtGivenPathsAsMissingWithoutAScan() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        let kept = item(in: folder, path: "kept.jpg")
        let trashed = item(in: folder, path: "Trip/trashed.jpg")
        try await store.save([kept, trashed])

        let now = Date(timeIntervalSince1970: 5000)
        let marked = try await store.markMissing(inFolder: folder.id, relativePaths: ["Trip/trashed.jpg", "unknown.jpg"], now: now)
        #expect(marked == [trashed.id])
        #expect(try await store.items(inFolder: folder.id).map(\.id) == [kept.id])
        #expect(try await store.item(id: trashed.id)?.missingSince == now)
        // Already missing: nothing more to mark.
        #expect(try await store.markMissing(inFolder: folder.id, relativePaths: ["Trip/trashed.jpg"]).isEmpty)

        // The file comes back and a scan finds it: same identity.
        _ = try await store.reconcile(folderID: folder.id, presentIDs: [kept.id, trashed.id])
        #expect(try await store.item(id: trashed.id)?.isMissing == false)
    }

    @Test func reconcileMarksMissingAndRestores() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        let kept = item(in: folder, path: "kept.jpg")
        let gone = item(in: folder, path: "gone.jpg")
        try await store.save([kept, gone])

        let now = Date(timeIntervalSince1970: 5000)
        let newlyMissing = try await store.reconcile(folderID: folder.id, presentIDs: [kept.id], now: now)
        #expect(newlyMissing == [gone.id])
        #expect(try await store.items(inFolder: folder.id).map(\.id) == [kept.id])
        #expect(try await store.items(inFolder: folder.id, includeMissing: true).count == 2)

        // The file comes back: same identity, flag cleared.
        _ = try await store.reconcile(folderID: folder.id, presentIDs: [kept.id, gone.id], now: now)
        #expect(try await store.item(id: gone.id)?.isMissing == false)

        // Gone for good: purged after the retention period.
        _ = try await store.reconcile(folderID: folder.id, presentIDs: [kept.id], now: now)
        let purged = try await store.purgeMissing(olderThan: 10, now: now.addingTimeInterval(60))
        #expect(purged == 1)
        #expect(try await store.item(id: gone.id) == nil)
    }

    @Test func deletingAFolderDeletesItsItems() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        try await store.save(item(in: folder, path: "a.jpg"))

        try await store.deleteFolder(id: folder.id)
        #expect(try await store.items(inFolder: folder.id, includeMissing: true).isEmpty)
    }

    @Test func metadataBatchesAndUserDecisionsRoundTrip() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        var photo = item(in: folder, path: "a.jpg")
        try await store.save(photo)
        #expect(try await store.itemsNeedingMetadata(inFolder: folder.id, limit: 10).count == 1)

        photo.pixelWidth = 6000
        photo.pixelHeight = 4000
        photo.metadataRead = Date(timeIntervalSince1970: 2000)
        photo.rating = 4
        photo.flag = .picked
        photo.keywords = ["lapland", "winter"]
        try await store.save(photo)

        #expect(try await store.itemsNeedingMetadata(inFolder: folder.id, limit: 10).isEmpty)
        let reloaded = try #require(try await store.item(id: photo.id))
        #expect(reloaded.rating == 4 && reloaded.flag == .picked && reloaded.keywords == ["lapland", "winter"])
        #expect(reloaded.pixelWidth == 6000)
    }

    @Test func searchesFileNamesAndKeywords() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        var aurora = item(in: folder, path: "DSCF0001.RAF")
        aurora.keywords = ["aurora", "night"]
        var road = item(in: folder, path: "road-trip.jpg")
        try await store.save([aurora, road])

        #expect(try await store.search("auro").map(\.id) == [aurora.id])
        #expect(try await store.search("road").map(\.id) == [road.id])
        #expect(try await store.search("DSCF").map(\.id) == [aurora.id])
        #expect(try await store.search("zzz").isEmpty)
        #expect(try await store.search("  ").isEmpty)
        road.keywords = ["aurora"]
        try await store.save(road)
        #expect(try await store.search("aurora").count == 2)
    }

    @Test func searchesByAnyPartWithoutCaseOrAccents() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        var fuji = item(in: folder, path: "Trip/DSCF1234.RAF")
        fuji.keywords = ["Été", "Écosse"]
        var canon = item(in: folder, path: "IMG_1299.CR2")
        canon.keywords = ["Hiver"]
        let named = item(in: folder, path: "Été 2024/100% crop.jpg")
        try await store.save([fuji, canon, named])

        // Any part of a name, not only the start of a word.
        #expect(try await store.search("1234").map(\.id) == [fuji.id])
        #expect(try await Set(store.search("12").map(\.id)) == [fuji.id, canon.id])
        #expect(try await store.search(".cr2").map(\.id) == [canon.id])
        // Accents and case don't count, in keywords as in names.
        #expect(try await store.search("ete").map(\.id) == [fuji.id])
        #expect(try await store.search("ECOSSE").map(\.id) == [fuji.id])
        // Every word must be found, in the name or in a keyword.
        #expect(try await store.search("hiver img").map(\.id) == [canon.id])
        #expect(try await store.search("hiver dscf").isEmpty)
        // The folder a file is in isn't part of its name; wildcards are plain characters.
        #expect(try await store.search("2024").isEmpty)
        #expect(try await store.search("0%").map(\.id) == [named.id])
        #expect(try await store.search("img_").map(\.id) == [canon.id])
    }

    @Test func searchFollowsRenamesAndKeywordEdits() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        var photo = item(in: folder, path: "DSCF0001.RAF")
        photo.keywords = ["aurora"]
        try await store.save(photo)

        photo.fileName = "Northern lights.RAF"
        photo.keywords = ["night"]
        try await store.save(photo)
        #expect(try await store.search("dscf").isEmpty)
        #expect(try await store.search("aurora").isEmpty)
        #expect(try await store.search("lights night").map(\.id) == [photo.id])
    }

    @Test func observesChanges() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        var iterator = store.observeItems(inFolder: folder.id).makeAsyncIterator()
        let initial = try await iterator.next()
        #expect(initial?.isEmpty == true)

        try await store.save(item(in: folder, path: "a.jpg"))
        let afterInsert = try await iterator.next()
        #expect(afterInsert?.count == 1)
    }

    // MARK: - Writers own their columns

    @Test func everyColumnHasOneOwner() async throws {
        let (store, _) = try makeStore()
        // SQLite names columns without case ("folderId" in the schema, `folderID` in the record).
        let columns = try await store.writer.read { db in try db.columns(in: "item").map { $0.name.lowercased() } }
        // Identity, and what `reconcile` and `markMissing` write on rows they read in the same transaction.
        let others = ["id", "folderID", "isMissing", "missingSince"]
        let owned = (CatalogItem.fileColumns + CatalogItem.headerColumns + CatalogItem.decisionColumns + others).map { $0.lowercased() }
        #expect(owned.count == Set(owned).count)
        #expect(Set(owned).symmetricDifference(columns).isEmpty)
    }

    /// A rating saved while a batch of headers is read survives the batch.
    @Test func headersReadMeanwhileLeaveTheDecisionsAlone() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        try await store.save(item(in: folder, path: "a.jpg"))
        var read = try #require(try await store.itemsNeedingMetadata(inFolder: folder.id, limit: 10).first)

        var rated = read
        rated.rating = 4
        rated.hasEdit = true
        rated.sidecarModified = Date(timeIntervalSince1970: 3000)
        try await store.saveDecisions(of: rated)

        read.pixelWidth = 6000
        read.fingerprint = "abc"
        read.metadataRead = Date(timeIntervalSince1970: 2000)
        try await store.saveMetadata([read])

        let reloaded = try #require(try await store.item(id: read.id))
        #expect(reloaded.rating == 4 && reloaded.hasEdit && reloaded.sidecarModified == Date(timeIntervalSince1970: 3000))
        #expect(reloaded.pixelWidth == 6000 && reloaded.fingerprint == "abc" && !reloaded.needsMetadata)
    }

    /// A header read before its file changed is not stored: the new file still needs reading.
    @Test func headersOfAFileChangedMeanwhileAreDropped() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        try await store.save(item(in: folder, path: "a.jpg"))
        var read = try #require(try await store.itemsNeedingMetadata(inFolder: folder.id, limit: 10).first)

        var changed = read
        changed.contentModified = Date(timeIntervalSince1970: 5000)
        try await store.saveListing([changed], decisionsRead: [:])

        read.pixelWidth = 6000
        read.metadataRead = Date(timeIntervalSince1970: 2000)
        try await store.saveMetadata([read])
        let reloaded = try #require(try await store.item(id: read.id))
        #expect(reloaded.pixelWidth == nil && reloaded.needsMetadata)
    }

    /// A scan that read the sidecar before the app wrote it again keeps the app's decisions, and never
    /// puts back the header it listed the file without.
    @Test func aListingKeepsDecisionsAndHeadersWrittenMeanwhile() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        let listed = item(in: folder, path: "a.jpg")
        try await store.save(listed)

        var meanwhile = listed
        meanwhile.rating = 5
        meanwhile.sidecarModified = Date(timeIntervalSince1970: 4000)
        try await store.saveDecisions(of: meanwhile)
        meanwhile.pixelWidth = 6000
        meanwhile.metadataRead = Date(timeIntervalSince1970: 2000)
        try await store.saveMetadata([meanwhile])

        var scanned = listed
        scanned.relativePath = "renamed.jpg"
        scanned.rating = 2
        scanned.sidecarModified = Date(timeIntervalSince1970: 3000)
        try await store.saveListing([scanned], decisionsRead: [listed.id: listed.sidecarModified])

        let reloaded = try #require(try await store.item(id: listed.id))
        #expect(reloaded.relativePath == "renamed.jpg")
        #expect(reloaded.rating == 5 && reloaded.sidecarModified == Date(timeIntervalSince1970: 4000))
        #expect(reloaded.pixelWidth == 6000 && !reloaded.needsMetadata)
    }

    @Test func aListingTakesTheSidecarItReadWhenNothingWroteSince() async throws {
        let (store, folder) = try makeStore()
        try await store.save(folder)
        let listed = item(in: folder, path: "a.jpg")
        try await store.save(listed)

        var scanned = listed
        scanned.rating = 2
        scanned.sidecarModified = Date(timeIntervalSince1970: 3000)
        let new = item(in: folder, path: "b.jpg")
        try await store.saveListing([scanned, new], decisionsRead: [listed.id: nil])

        #expect(try await store.item(id: listed.id)?.rating == 2)
        #expect(try await store.item(id: new.id) != nil)
    }
}
