import Foundation
@testable import LibraryKit
import Testing

@MainActor
struct UndoableStepsTests {
    /// A step of the fake change: adding a value or taking it away.
    private enum Step: Sendable, Equatable {
        case add(Int)
        case remove(Int)
    }

    /// What the steps change, and how the next one fails.
    private final class Values {
        var values: Set<Int> = []
        /// The next removal changes nothing, as a deletion refused in Photos' alert.
        var refusesRemoval = false
        /// The next step throws.
        var fails = false
    }

    private struct Failure: Error {}

    private func makeSteps(_ values: Values) -> UndoableSteps<Step> {
        UndoableSteps(category: "UndoableStepsTests") { step in
            if values.fails {
                values.fails = false
                throw Failure()
            }
            switch step {
            case let .add(value):
                values.values.insert(value)
                return .remove(value)
            case let .remove(value):
                if values.refusesRemoval {
                    values.refusesRemoval = false
                    return nil
                }
                values.values.remove(value)
                return .add(value)
            }
        }
    }

    /// An undo manager that groups by hand: tests have no run loop to close an event's group.
    private func makeUndoManager() -> UndoManager {
        let manager = UndoManager()
        manager.groupsByEvent = false
        return manager
    }

    /// Adds a value as one undo group, as an event of the run loop would.
    private func add(_ value: Int, with steps: UndoableSteps<Step>, _ manager: UndoManager) async throws {
        manager.beginUndoGrouping()
        defer { manager.endUndoGrouping() }
        let inverse = try await steps.run(.add(value))
        steps.register(inverse, named: "Add", with: manager)
    }

    @Test func anUndoAndItsRedoRevertEachOther() async throws {
        let values = Values()
        let steps = makeSteps(values)
        let manager = makeUndoManager()
        try await add(1, with: steps, manager)

        manager.undo()
        await steps.waitUntilIdle()
        #expect(values.values.isEmpty)
        #expect(manager.redoActionName == "Add")

        manager.redo()
        await steps.waitUntilIdle()
        #expect(values.values == [1])
        #expect(manager.canUndo)
    }

    @Test func aRefusedUndoIsRegisteredAgainRatherThanLeavingAnEmptyRedo() async throws {
        let values = Values()
        let steps = makeSteps(values)
        let manager = makeUndoManager()
        try await add(1, with: steps, manager)

        values.refusesRemoval = true
        manager.undo()
        await steps.waitUntilIdle()
        #expect(values.values == [1], "the removal was refused")
        #expect(!manager.canRedo, "nothing was undone, so nothing to redo")
        #expect(manager.canUndo)
        #expect(manager.undoActionName == "Add")

        // Tried again, the undo works and can be redone.
        manager.undo()
        await steps.waitUntilIdle()
        #expect(values.values.isEmpty)
        #expect(manager.canRedo)
        manager.redo()
        await steps.waitUntilIdle()
        #expect(values.values == [1])
    }

    @Test func aFailedUndoIsRegisteredAgain() async throws {
        let values = Values()
        let steps = makeSteps(values)
        let manager = makeUndoManager()
        try await add(1, with: steps, manager)

        values.fails = true
        manager.undo()
        await steps.waitUntilIdle()
        #expect(values.values == [1])
        #expect(!manager.canRedo)
        #expect(manager.undoActionName == "Add")
    }

    @Test func aFailedRedoLeavesNoUndoThatDoesNothing() async throws {
        let values = Values()
        let steps = makeSteps(values)
        let manager = makeUndoManager()
        try await add(1, with: steps, manager)
        manager.undo()
        await steps.waitUntilIdle()

        values.fails = true
        manager.redo()
        await steps.waitUntilIdle()
        #expect(values.values.isEmpty, "the redo failed")
        #expect(!manager.canUndo, "the undo the redo registered had nothing to revert")
    }

    @Test func anUndoBelowARefusedOneStillWorks() async throws {
        let values = Values()
        let steps = makeSteps(values)
        let manager = makeUndoManager()
        try await add(1, with: steps, manager)
        try await add(2, with: steps, manager)

        values.refusesRemoval = true
        manager.undo()
        await steps.waitUntilIdle()
        #expect(values.values == [1, 2])

        manager.undo()
        await steps.waitUntilIdle()
        #expect(values.values == [1], "the undo put back is the last one")
        manager.undo()
        await steps.waitUntilIdle()
        #expect(values.values.isEmpty)
    }
}
