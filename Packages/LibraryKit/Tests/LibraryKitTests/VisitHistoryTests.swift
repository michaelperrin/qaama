@testable import LibraryKit
import Testing

struct VisitHistoryTests {
    private let everything: (String) -> Bool = { _ in true }

    /// Goes back as a window does: the history leads, then the window tells where it got.
    private func back(_ history: inout VisitHistory<String, Int>, from current: String, where isThere: (String) -> Bool) -> String? {
        guard let step = history.goBack(from: current, where: isThere) else { return nil }
        history.moved(from: current, to: step.location)
        return step.location
    }

    private func forward(_ history: inout VisitHistory<String, Int>, from current: String) -> String? {
        guard let step = history.goForward(from: current, where: everything) else { return nil }
        history.moved(from: current, to: step.location)
        return step.location
    }

    @Test func movesAreRetracedBackThenForward() {
        var history = VisitHistory<String, Int>()
        #expect(history.previous(from: "photos", where: everything) == nil && history.goBack(from: "photos", where: everything) == nil)

        history.moved(from: "photos", to: "album")
        history.moved(from: "album", to: "folder")
        #expect(history.previous(from: "folder", where: everything) == "album" && history.next(from: "folder", where: everything) == nil)

        #expect(back(&history, from: "folder", where: everything) == "album")
        #expect(history.next(from: "album", where: everything) == "folder")
        #expect(back(&history, from: "album", where: everything) == "photos")
        #expect(history.previous(from: "photos", where: everything) == nil)
        #expect(forward(&history, from: "photos") == "album")
        #expect(forward(&history, from: "album") == "folder")
        #expect(history.next(from: "folder", where: everything) == nil && history.previous(from: "folder", where: everything) == "album")
    }

    @Test func aMoveMadeAfterGoingBackDropsWhatWasAhead() {
        var history = VisitHistory<String, Int>()
        history.moved(from: "photos", to: "album")
        #expect(back(&history, from: "album", where: everything) == "photos")
        history.moved(from: "photos", to: "folder")
        #expect(history.next(from: "folder", where: everything) == nil)
        #expect(history.previous(from: "folder", where: everything) == "photos")
    }

    @Test func aPlaceLeftThroughALinkIsPutBackAsItWas() {
        var history = VisitHistory<String, Int>()
        history.moved(from: "folder", to: "photos")
        history.visit("iceland", from: "photos", leaving: 42)
        history.moved(from: "photos", to: "iceland")
        #expect(history.previous(from: "iceland", where: everything) == "photos")

        let step = history.goBack(from: "iceland", where: everything)
        #expect(step?.location == "photos" && step?.place == 42)
        history.moved(from: "iceland", to: "photos")
        // The step before was a plain move: nothing to put back but the place itself.
        let before = history.goBack(from: "photos", where: everything)
        #expect(before?.location == "folder" && before?.place == nil)
    }

    @Test func aPlaceThatIsGoneIsSteppedOver() {
        var history = VisitHistory<String, Int>()
        history.moved(from: "photos", to: "card")
        history.moved(from: "card", to: "album")
        let unplugged: (String) -> Bool = { $0 != "card" }
        #expect(history.previous(from: "album", where: unplugged) == "photos")
        #expect(back(&history, from: "album", where: unplugged) == "photos")
        #expect(history.previous(from: "photos", where: everything) == nil, "the card was dropped on the way")
        #expect(history.next(from: "photos", where: everything) == "album")
    }

    @Test func aStepThatLeadsWhereTheWindowIsIsSteppedOver() {
        var history = VisitHistory<String, Int>()
        // The window fell back on Photos from an album that was removed under it.
        history.moved(from: "photos", to: "album")
        history.moved(from: "album", to: "photos")
        #expect(history.previous(from: "photos", where: { $0 != "album" }) == nil)
        #expect(history.goBack(from: "photos", where: { $0 != "album" }) == nil)
        // A later move is still noted: nothing was left expected.
        history.moved(from: "photos", to: "folder")
        #expect(history.previous(from: "folder", where: everything) == "photos")
    }

    @Test func onlyTheLastStepsAreKept() {
        var history = VisitHistory<Int, Int>()
        for step in 0 ..< VisitHistory<Int, Int>.limit + 10 {
            history.moved(from: step, to: step + 1)
        }
        var current = VisitHistory<Int, Int>.limit + 10
        var steps = 0
        while let step = history.goBack(from: current, where: { _ in true }) {
            history.moved(from: current, to: step.location)
            current = step.location
            steps += 1
        }
        #expect(steps == VisitHistory<Int, Int>.limit && current == 10)
    }
}
