import Foundation
@testable import LibraryKit
import Synchronization
import Testing

/// The observation of a folder as the app runs it: an on-disk catalog (a `DatabasePool`, which
/// reads beside the writer; the in-memory one of the other tests is a queue, which can't).
struct CatalogObservationTests {
    private func makeStore() throws -> (CatalogStore, CatalogFolder, URL) {
        let base = FileManager.default.temporaryDirectory.appending(path: "CatalogObservationTests-\(UUID().uuidString)")
        let store = try CatalogStore(url: base.appending(path: "catalog.sqlite"))
        return (store, CatalogFolder(bookmark: Data(), displayName: "Lapland"), base)
    }

    private func item(in folder: CatalogFolder, path: String) -> CatalogItem {
        CatalogItem(folderID: folder.id, relativePath: path, fileType: "public.jpeg", fileSize: 1234,
                    contentModified: Date(timeIntervalSince1970: 1000))
    }

    /// Holds the next fetch of the observation until it is let go, and records the order of events.
    private final class FetchGate: Sendable {
        private let state = Mutex<(armed: Bool, events: [String])>((false, []))
        private let semaphore = DispatchSemaphore(value: 0)

        var events: [String] {
            state.withLock { $0.events }
        }

        func arm() {
            state.withLock { $0.armed = true }
        }

        func record(_ event: String) {
            state.withLock { $0.events.append(event) }
        }

        func release() {
            semaphore.signal()
        }

        /// Called by the observation before each fetch, on the queue it fetches on. Gives up after a
        /// few seconds, so a fetch that blocks the writer fails the test instead of hanging it.
        func beforeFetch() {
            let blocks = state.withLock { state in
                defer { state.armed = false }
                return state.armed
            }
            guard blocks else { return }
            record("fetch blocked")
            record(semaphore.wait(timeout: .now() + 3) == .success ? "fetch resumed" : "fetch timed out")
        }

        func waitUntilBlocked() async {
            for _ in 0 ..< 600 where !events.contains("fetch blocked") {
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
    }

    /// A write commits while the observation is still reading the folder again after the previous
    /// one: with 5,000 photos that read takes about 100 ms, which every rating used to wait for.
    @Test func aWriteDoesNotWaitForTheObservationToReadAgain() async throws {
        let (store, folder, base) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        try await store.save(folder)
        var photo = item(in: folder, path: "a.jpg")
        try await store.save(photo)

        let gate = FetchGate()
        var iterator = store.observeItems(inFolder: folder.id, query: .default, beforeEachFetch: gate.beforeFetch).makeAsyncIterator()
        #expect(try await iterator.next()?.map(\.rating) == [0])

        gate.arm()
        photo.rating = 3
        try await store.saveDecisions(of: photo)
        await gate.waitUntilBlocked()
        photo.rating = 4
        try await store.saveDecisions(of: photo)
        gate.record("written")
        gate.release()

        // The read held back still delivers what the catalog holds in the end.
        var delivered = try await iterator.next()
        while delivered?.first?.rating != 4, let next = try await iterator.next() {
            delivered = next
        }
        #expect(delivered?.map(\.rating) == [4])
        #expect(gate.events == ["fetch blocked", "written", "fetch resumed"])
    }

    /// While the consumer is busy, the listings it hasn't taken yet give way to the latest: the
    /// metadata phase saves a hundred batches, the grid needn't show each one.
    @Test func aBusyConsumerGetsTheLatestListingRatherThanEveryOne() async throws {
        let (store, folder, base) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        try await store.save(folder)
        var photo = item(in: folder, path: "a.jpg")
        try await store.save(photo)

        var iterator = store.observeItems(inFolder: folder.id).makeAsyncIterator()
        _ = try await iterator.next()
        let writes = 20
        for run in 1 ... writes {
            photo.keywords = ["keyword \(run)"]
            try await store.saveDecisions(of: photo)
        }
        var deliveries = 0
        var delivered: [CatalogItem]?
        repeat {
            delivered = try await iterator.next()
            deliveries += 1
        } while delivered?.first?.keywords != ["keyword \(writes)"]
        #expect(deliveries < writes / 2)
    }

    /// A write elsewhere in the catalog, or one that leaves the folder's listing as it was, isn't
    /// delivered again.
    @Test func anUnchangedListingIsNotDeliveredAgain() async throws {
        let (store, folder, base) = try makeStore()
        defer { try? FileManager.default.removeItem(at: base) }
        let other = CatalogFolder(bookmark: Data(), displayName: "Elsewhere")
        try await store.save(folder)
        try await store.save(other)
        var photo = item(in: folder, path: "a.jpg")
        try await store.save(photo)

        var iterator = store.observeItems(inFolder: folder.id).makeAsyncIterator()
        _ = try await iterator.next()
        try await store.save(item(in: other, path: "b.jpg"))
        try await store.saveDecisions(of: photo)
        photo.rating = 2
        try await store.saveDecisions(of: photo)
        #expect(try await iterator.next()?.map(\.rating) == [2])
    }
}
