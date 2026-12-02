@testable import RenderEngine
import Testing

struct HistogramScaleTests {
    /// A bump of midtones `height` tall over bins 100 to 140, and nothing else.
    private func midtones(_ height: Float) -> [Float] {
        (0 ..< Histogram.binCount).map { (100 ... 140).contains($0) ? height : 0 }
    }

    @Test func aSpikeOfNearlyClippedTonesDoesNotSetTheScale() throws {
        // The same photo reduced two ways: the near-black spike differs, the midtones don't.
        var thumbnail = midtones(100)
        var render = midtones(100)
        thumbnail[1] = 2000
        thumbnail[2] = 900
        render[1] = 600
        render[2] = 300
        let one = try #require(HistogramComputer.top(of: [thumbnail]))
        let other = try #require(HistogramComputer.top(of: [render]))
        #expect(one == 100 && other == 100)
    }

    @Test func aSingleTallBinCountsAveragedWithItsNeighbors() throws {
        var bins = midtones(100)
        // Three times the midtones, alone: a fifth of it once averaged, under the bump.
        bins[60] = 300
        #expect(try #require(HistogramComputer.top(of: [bins])) == 100)
        // The tallest channel sets the scale for all of them.
        #expect(try #require(HistogramComputer.top(of: [bins, midtones(250)])) == 250)
    }

    @Test func anImageOfOnlyClippedTonesKeepsAScale() throws {
        var black = [Float](repeating: 0, count: Histogram.binCount)
        black[0] = 50
        #expect(try #require(HistogramComputer.top(of: [black])) == 50)
        #expect(HistogramComputer.top(of: [[Float](repeating: 0, count: Histogram.binCount)]) == nil)
    }
}
