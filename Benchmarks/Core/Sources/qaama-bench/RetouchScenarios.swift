import BenchKit
import CoreImage
import EditModel
import Foundation
import RenderEngine

/// Scenario 4: the fill of one retouch stroke on the 24 MP photo, as `EditorModel` asks for it
/// when a stroke ends (off the main actor, once per stroke). `PatchFill` is in a target compiled
/// with -O in Debug too; the copies into and out of it are loops in RenderEngine, which are not:
/// the difference between the Debug and Release runs is theirs. Also the model masks of the
/// subject, the other thing a save during a gesture computes again.
enum RetouchScenarios {
    static var all: [Scenario] {
        [
            Scenario("retouch/fill") { try await fills() },
            Scenario("masks/subject") { try await subjectMask() },
        ]
    }

    static func fills() async throws -> [BenchResult] {
        let image = try PhotoFixture.shared().source.image
        let small = RenderScenarios.retouch
        let large = Retouch(points: (0 ..< 30).map { UnitPoint2D(x: 0.3 + Double($0) * 0.01, y: 0.45 + 0.05 * sin(Double($0) / 4)) }, radius: 0.03)
        var results: [BenchResult] = []
        for (name, retouch, what) in [("retouch/fill-small-24mp", small, "a 12-point stroke, radius 1.2% of the long edge"),
                                      ("retouch/fill-large-24mp", large, "a 30-point stroke, radius 3% of the long edge")]
        {
            let result = try await Measure.run(name, iterations: 3, warmup: 1, detail: "RetouchRenderer.fill of \(what), on 6000x4000") { _ in
                let fill = await Task.detached(priority: .userInitiated) { RetouchRenderer.fill(retouch, in: image) }.value
                guard fill != nil else { throw BenchSetupError("No fill for \(name)") }
            }
            results.append(result)
        }
        return results
    }

    static func subjectMask() async throws -> [BenchResult] {
        guard let proxy = try PhotoFixture.shared().source.proxy else { throw BenchSetupError("No proxy") }
        var found = false
        let result = await Measure.run("masks/subject-proxy", iterations: 3, warmup: 1,
                                       detail: "ModelMasks.resolve(.subject) on the 3000x2000 proxy (Vision, on device)")
        { _ in
            // The generated photo may have no subject: Vision then runs to the end and says so.
            found = await (try? ModelMasks.resolve(.subject(instances: nil), reference: proxy)) != nil
        }
        var described = result
        described.detail += found ? ", a subject found" : ", no subject found in the generated photo (the time is Vision's whole request)"
        return [described]
    }
}
