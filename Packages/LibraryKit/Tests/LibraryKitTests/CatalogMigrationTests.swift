import Foundation
import GRDB
import ImageIOKit
@testable import LibraryKit
import Testing

struct CatalogMigrationTests {
    /// A catalog as the version before folder search by substring left it, with one file in it.
    private func catalogBeforeFolderSearch() throws -> (DatabaseQueue, UUID) {
        let queue = try DatabaseQueue()
        try CatalogSchema.migrator.migrate(queue, upTo: "v3-photos-search")
        let folderID = UUID(), itemID = UUID()
        try queue.write { db in
            try db.execute(sql: "INSERT INTO folder (id, bookmark, displayName) VALUES (?, ?, ?)", arguments: [folderID, Data([1]), "Trip"])
            try db.execute(sql: """
            INSERT INTO item (id, folderID, relativePath, fileName, fileType, fileSize, contentModified, keywords)
            VALUES (?, ?, 'Écosse/DSCF1234.RAF', 'DSCF1234.RAF', 'com.fuji.raw-image', 1, ?, '["Été","Highlands"]')
            """, arguments: [itemID, folderID, Date(timeIntervalSince1970: 10)])
        }
        return (queue, itemID)
    }

    @Test func folderSearchMigrationFoldsExistingItems() throws {
        let (queue, itemID) = try catalogBeforeFolderSearch()
        try CatalogSchema.migrator.migrate(queue)

        try queue.read { db in
            let item = try #require(try CatalogItem.fetchOne(db, key: itemID))
            #expect(item.foldedName == "dscf1234.raf")
            #expect(item.foldedKeywords == "ete\nhighlands")
            #expect(item.keywords == ["Été", "Highlands"])
            // The full-text table and the triggers that fed it are gone.
            #expect(try !db.tableExists("item_fts"))
            #expect(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'trigger' AND tbl_name = 'item'").isEmpty)
        }
    }

    @Test func captureDateOverrideMigrationKeepsItemsAndStartsWithoutCorrections() throws {
        let queue = try DatabaseQueue()
        try CatalogSchema.migrator.migrate(queue, upTo: "v4-folder-search")
        let folderID = UUID(), itemID = UUID()
        let shot = Date(timeIntervalSince1970: 1_700_000_000)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO folder (id, bookmark, displayName) VALUES (?, ?, ?)", arguments: [folderID, Data([1]), "Trip"])
            try db.execute(sql: """
            INSERT INTO item (id, folderID, relativePath, fileName, fileType, fileSize, contentModified, captureDate)
            VALUES (?, ?, 'DSCF1234.RAF', 'DSCF1234.RAF', 'com.fuji.raw-image', 1, ?, ?)
            """, arguments: [itemID, folderID, Date(timeIntervalSince1970: 10), shot])
        }
        try CatalogSchema.migrator.migrate(queue)

        try queue.write { db in
            var item = try #require(try CatalogItem.fetchOne(db, key: itemID))
            #expect(item.captureDate == shot && item.captureDateOverride == nil && item.effectiveCaptureDate == shot)
            item.captureDateOverride = shot.addingTimeInterval(3600)
            try item.save(db)
            let reloaded = try #require(try CatalogItem.fetchOne(db, key: itemID))
            #expect(reloaded.effectiveCaptureDate == shot.addingTimeInterval(3600) && reloaded.captureDate == shot)
        }
    }

    @Test func locationOverrideMigrationKeepsTheHeadersPosition() throws {
        let queue = try DatabaseQueue()
        try CatalogSchema.migrator.migrate(queue, upTo: "v7-folder-location")
        let folderID = UUID(), itemID = UUID()
        try queue.write { db in
            try db.execute(sql: "INSERT INTO folder (id, bookmark, displayName) VALUES (?, ?, ?)", arguments: [folderID, Data([1]), "Trip"])
            try db.execute(sql: """
            INSERT INTO item (id, folderID, relativePath, fileName, fileType, fileSize, contentModified, latitude, longitude, metadataRead)
            VALUES (?, ?, 'a.jpg', 'a.jpg', 'public.jpeg', 1, ?, 48.8584, 2.2945, ?)
            """, arguments: [itemID, folderID, Date(timeIntervalSince1970: 10), Date(timeIntervalSince1970: 20)])
        }
        try CatalogSchema.migrator.migrate(queue)

        try queue.write { db in
            var item = try #require(try CatalogItem.fetchOne(db, key: itemID))
            let header = GeoCoordinate(latitude: 48.8584, longitude: 2.2945)
            #expect(item.locationCorrection == nil && item.effectiveLocation == header)
            #expect(!item.needsMetadata, "nothing to read again")
            item.locationCorrection = .place(GeoCoordinate(latitude: 45.764, longitude: 4.8357))
            try item.save(db)
            var reloaded = try #require(try CatalogItem.fetchOne(db, key: itemID))
            #expect(reloaded.effectiveLocation == GeoCoordinate(latitude: 45.764, longitude: 4.8357) && reloaded.location == header)
            reloaded.locationCorrection = .removed
            try reloaded.save(db)
            reloaded = try #require(try CatalogItem.fetchOne(db, key: itemID))
            #expect(reloaded.locationCorrection == .removed && reloaded.effectiveLocation == nil && reloaded.location == header)
        }
    }

    @Test func locationMigrationStartsThePhotosIndexOver() throws {
        let queue = try DatabaseQueue()
        try CatalogSchema.migrator.migrate(queue, upTo: "v5-capture-date-override")
        try queue.write { db in
            try db.execute(sql: "INSERT INTO photosAsset (id, fileName, nameStem, foldedName) VALUES ('a', 'a.jpg', 'a', 'a.jpg')")
            try db.execute(sql: "INSERT INTO photosAssetKeyword (assetID, keyword, folded) VALUES ('a', 'Été', 'ete')")
            try db.execute(sql: "INSERT INTO photosIndexState (id, changeToken) VALUES (1, ?)", arguments: [Data([1])])
        }
        try CatalogSchema.migrator.migrate(queue)

        try queue.write { db in
            // No row knows its position yet: without a token, the next pass reads the whole library again.
            #expect(try PhotosAssetEntry.fetchCount(db) == 0)
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM photosAssetKeyword") == 0)
            #expect(try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM photosIndexState") == 0)
            try PhotosAssetEntry(id: "a", fileName: "a.jpg", captureDate: nil, isRAW: false,
                                 location: GeoCoordinate(latitude: 48.8566, longitude: 2.3522)).save(db)
            #expect(try PhotosAssetEntry.fetchOne(db, key: "a")?.location?.longitude == 2.3522)
        }
    }

    @Test func folderLocationMigrationHasEveryHeaderReadAgain() throws {
        let queue = try DatabaseQueue()
        try CatalogSchema.migrator.migrate(queue, upTo: "v6-photos-location")
        let folderID = UUID(), itemID = UUID()
        try queue.write { db in
            try db.execute(sql: "INSERT INTO folder (id, bookmark, displayName) VALUES (?, ?, ?)", arguments: [folderID, Data([1]), "Trip"])
            try db.execute(sql: """
            INSERT INTO item (id, folderID, relativePath, fileName, fileType, fileSize, contentModified, pixelWidth, pixelHeight, metadataRead, rating)
            VALUES (?, ?, 'DSCF1234.RAF', 'DSCF1234.RAF', 'com.fuji.raw-image', 1, ?, 6000, 4000, ?, 4)
            """, arguments: [itemID, folderID, Date(timeIntervalSince1970: 10), Date(timeIntervalSince1970: 20)])
        }
        try CatalogSchema.migrator.migrate(queue)

        try queue.write { db in
            var item = try #require(try CatalogItem.fetchOne(db, key: itemID))
            // What was known stays (the grid keeps its shapes and decisions); the position is to be read.
            #expect(item.needsMetadata && item.location == nil && item.pixelWidth == 6000 && item.rating == 4)
            item.location = GeoCoordinate(latitude: 48.8584, longitude: 2.2945)
            try item.save(db)
            #expect(try CatalogItem.fetchOne(db, key: itemID)?.location == GeoCoordinate(latitude: 48.8584, longitude: 2.2945))
        }
    }

    @Test func itemsStaySearchableAndWritableAfterTheMigration() throws {
        let (queue, itemID) = try catalogBeforeFolderSearch()
        try CatalogSchema.migrator.migrate(queue)

        try queue.write { db in
            var item = try #require(try CatalogItem.fetchOne(db, key: itemID))
            item.keywords.append("Glencoe")
            try item.save(db)
            let found = try String.fetchAll(db, sql: "SELECT fileName FROM item WHERE foldedKeywords LIKE '%glen%' AND foldedName LIKE '%1234%'")
            #expect(found == ["DSCF1234.RAF"])
        }
    }

    /// Edited photos have their sidecar read again at the next scan, which fills the digest; the
    /// others keep the date of the sidecar they have.
    @Test func recipeDigestMigrationHasTheSidecarsOfEditedPhotosReadAgain() throws {
        let queue = try DatabaseQueue()
        try CatalogSchema.migrator.migrate(queue, upTo: "v10-photos-edited")
        let folderID = UUID(), edited = UUID(), rated = UUID()
        let sidecarDate = Date(timeIntervalSince1970: 20)
        try queue.write { db in
            try db.execute(sql: "INSERT INTO folder (id, bookmark, displayName) VALUES (?, ?, ?)", arguments: [folderID, Data([1]), "Trip"])
            for (id, name, hasEdit) in [(edited, "a.jpg", true), (rated, "b.jpg", false)] {
                try db.execute(sql: """
                INSERT INTO item (id, folderID, relativePath, fileName, fileType, fileSize, contentModified, hasEdit, rating, sidecarModified)
                VALUES (?, ?, ?, ?, 'public.jpeg', 1, ?, ?, 3, ?)
                """, arguments: [id, folderID, name, name, Date(timeIntervalSince1970: 10), hasEdit, sidecarDate])
            }
        }
        try CatalogSchema.migrator.migrate(queue)

        try queue.read { db in
            let editedItem = try #require(try CatalogItem.fetchOne(db, key: edited))
            let ratedItem = try #require(try CatalogItem.fetchOne(db, key: rated))
            #expect(editedItem.sidecarModified == nil && editedItem.recipeDigest == nil && editedItem.rating == 3)
            #expect(ratedItem.sidecarModified == sidecarDate)
        }
    }
}
