@testable import LibraryKit
import Testing

/// The pure parts of how the Photos source lists and looks up photos off the main actor.
struct PhotosLookupTests {
    // MARK: - ListingGate

    @Test func onlyTheLatestListingStartedIsApplied() {
        var gate = ListingGate()
        let first = gate.issue()
        let second = gate.issue()
        // The first listing comes back last: the second, started after it, wins.
        #expect(gate.admits(second))
        #expect(!gate.admits(first))
    }

    @Test func aListingStartedAfterAnotherOutdatesItEvenOnceApplied() {
        var gate = ListingGate()
        let search = gate.issue()
        #expect(gate.admits(search))
        let refetch = gate.issue()
        #expect(!gate.admits(search))
        #expect(gate.admits(refetch))
    }

    // MARK: - BatchLookup

    @Test func missingIdentifiersAreFetchedInASingleCall() {
        var cache = ["a": 1]
        var calls: [[String]] = []
        let values = BatchLookup.resolve(["c", "a", "b", "c"], cache: &cache) { missing in
            calls.append(missing)
            return ["b": 2, "c": 3]
        }
        #expect(calls == [["c", "b"]])
        // In the order asked, each once.
        #expect(values == [3, 1, 2])
        #expect(cache == ["a": 1, "b": 2, "c": 3])
    }

    @Test func unknownIdentifiersAreLeftOutAndNotCached() {
        var cache: [String: Int] = [:]
        let values = BatchLookup.resolve(["x", "y"], cache: &cache) { _ in ["y": 7] }
        #expect(values == [7])
        #expect(cache == ["y": 7])
    }

    @Test func nothingIsFetchedWhenTheCacheHoldsEveryIdentifier() {
        var cache = ["a": 1, "b": 2]
        var fetched = false
        let values = BatchLookup.resolve(["b", "a"], cache: &cache) { _ in
            fetched = true
            return [:]
        }
        #expect(!fetched)
        #expect(values == [2, 1])
    }

    // MARK: - Default lookup

    @MainActor
    @Test func theDefaultLookupLeavesUnknownIdentifiersOut() {
        let source = SampleLibrarySource(count: 3)
        let ids = source.assets.map(\.id)
        let found = source.unorderedAssets(withIDs: [ids[2], "missing", ids[0]]).map(\.id)
        #expect(Set(found) == [ids[0], ids[2]])
    }
}
