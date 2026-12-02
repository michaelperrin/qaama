@testable import EditorKit
import ImageIOKit
import Testing

@MainActor
struct CoordinateTextTests {
    private func read(_ text: String) -> GeoCoordinate? {
        CoordinateText.coordinate(in: text)
    }

    private func expect(_ text: String, _ latitude: Double, _ longitude: Double, sourceLocation: SourceLocation = #_sourceLocation) {
        let found = read(text)
        #expect(found?.isAlmostEqual(to: GeoCoordinate(latitude: latitude, longitude: longitude)) == true, "\(text)",
                sourceLocation: sourceLocation)
    }

    @Test func writesDecimalDegreesItReadsBack() {
        let place = GeoCoordinate(latitude: -33.856784, longitude: 151.215297)
        #expect(CoordinateText.string(for: place) == "-33.856784, 151.215297")
        #expect(read(CoordinateText.string(for: place)) == place)
    }

    @Test func readsDecimalDegrees() {
        expect("48.8584, 2.2945", 48.8584, 2.2945)
        expect("  48.8584,2.2945\n", 48.8584, 2.2945)
        expect("48.8584 2.2945", 48.8584, 2.2945)
        expect("-33.8568; 151.2153", -33.8568, 151.2153)
        expect("48.8584° N, 2.2945° E", 48.8584, 2.2945)
        expect("33.8568° S, 70.6693° W", -33.8568, -70.6693)
        expect("N 48.8584 E 2.2945", 48.8584, 2.2945)
        expect("2.2945 E, 48.8584 N", 48.8584, 2.2945)
    }

    @Test func readsDegreesMinutesAndSeconds() {
        expect(#"48°51'30.2"N 2°17'40.2"E"#, 48.858389, 2.294500)
        expect("48° 51′ 30.2″ N, 2° 17′ 40.2″ E", 48.858389, 2.294500)
        expect("33°51'S 151°12'E", -33.85, 151.2)
    }

    @Test func readsTheLinksOfMaps() {
        expect("https://maps.apple.com/?ll=48.8584,2.2945&q=Tour%20Eiffel", 48.8584, 2.2945)
        expect("https://maps.apple.com/place?coordinate=48.8584,2.2945&name=Eiffel%20Tower", 48.8584, 2.2945)
        expect("https://www.google.com/maps/place/Eiffel+Tower/@48.8583701,2.2944813,17z/data=!3m1", 48.8583701, 2.2944813)
        expect("https://www.google.com/maps/search/?api=1&query=48.8584,2.2945", 48.8584, 2.2945)
        expect("geo:48.8584,2.2945,35;u=10", 48.8584, 2.2945)
    }

    @Test func leavesAnythingElse() {
        for text in ["", "Eiffel Tower", "Photo 12 of 300", "48.8584", "48.8584, 2.2945, 35", "91, 2", "48, 181",
                     "48 N, 2 N", "2 E, 48 E", "-48 N, 2 E", "48°61'N 2°E", "48.5°30'N 2°E",
                     "https://maps.apple/p/abcdef", "https://example.com/", "file:///tmp/48.8,2.2"]
        {
            #expect(read(text) == nil, "\(text)")
        }
    }

    @Test func theClipboardReadsWhatAnotherAppCopiedOnlyToPaste() {
        var text: String?
        var count = 0
        var reads = 0
        let pasteboard = TextPasteboard(read: { reads += 1; return text }, write: { text = $0; count += 1 },
                                        hasText: { text != nil }, changeCount: { count })
        let clipboard = LocationClipboard(pasteboard: pasteboard)
        #expect(!clipboard.canPaste && clipboard.pastedLocation() == nil)

        // Copied here: pasted without reading the pasteboard.
        reads = 0
        let paris = GeoCoordinate(latitude: 48.8584, longitude: 2.2945)
        clipboard.copy(paris)
        #expect(text == "48.858400, 2.294500" && clipboard.canPaste)
        #expect(clipboard.pastedLocation() == paris && reads == 0)

        // Another app copies a link of Maps: offered without reading it, read on pasting.
        text = "https://maps.apple.com/?ll=45.764,4.8357"
        count += 1
        clipboard.refresh()
        #expect(clipboard.canPaste && reads == 0)
        #expect(clipboard.pastedLocation() == GeoCoordinate(latitude: 45.764, longitude: 4.8357) && reads == 1)

        // Then a sentence: offered too, but no place to paste.
        text = "See you in Lyon"
        count += 1
        #expect(clipboard.pastedLocation() == nil)
        text = nil
        count += 1
        clipboard.refresh()
        #expect(!clipboard.canPaste)
    }
}
