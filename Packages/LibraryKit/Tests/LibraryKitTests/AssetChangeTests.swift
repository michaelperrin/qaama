import Foundation
@testable import LibraryKit
import Testing

/// The default batch write, one photo after the other through the setters.
@MainActor
struct AssetChangeTests {
    @Test func theDefaultWriteGoesThroughTheSettersAndKeysFailuresByPosition() async {
        let source = SampleLibrarySource(count: 3)
        source.capabilities.remove(.captureDate)
        let assets = Array(source.assets)

        let failures = await source.write([
            AssetChangeRequest(asset: assets[0], change: .rating(4)),
            AssetChangeRequest(asset: assets[1], change: .captureDate(Date(timeIntervalSince1970: 0))),
            AssetChangeRequest(asset: assets[2], change: .flag(.picked)),
        ])

        #expect(Set(failures.keys) == [1])
        #expect(source.asset(id: assets[0].id)?.rating == 4)
        #expect(source.asset(id: assets[2].id)?.flag == .picked)
    }
}
