import EditModel
import Foundation

/// One step of a photo's edit history, as the History tab lists it: what was done, when, and the
/// recipe it left, which is what going back to the step restores.
///
/// The recipe is held whole rather than as a difference from the step before: any step can then
/// be shown or restored alone, whatever happened to the others.
public nonisolated struct EditHistoryEntry: Identifiable, Equatable, Codable, Sendable {
    /// A setting's amount before and after a step that moved that setting alone.
    public struct ValueChange: Equatable, Codable, Sendable {
        public var from: Double
        public var to: Double

        public init(from: Double, to: Double) {
            self.from = from
            self.to = to
        }
    }

    public let id: UUID
    /// What the Edit menu calls the step ("Exposure", "Rotate Right").
    public let name: String
    /// What the step did to the one setting it moved, when it moved one; shown next to its name.
    public var values: ValueChange?
    public let date: Date
    /// The edit once the step was made.
    public let recipe: EditRecipe

    public init(id: UUID = UUID(), name: String, values: ValueChange? = nil, date: Date = Date(), recipe: EditRecipe) {
        self.id = id
        self.name = name
        self.values = values
        self.date = date
        self.recipe = recipe
    }
}

/// What is kept of a photo's history, and how it is listed.
public nonisolated enum EditHistoryLog {
    /// How many steps of a photo are kept from one session to the next, the newest ones.
    public static let keptCount = 200

    /// The history a session continues: what was kept of the photo, down to the edit it has now.
    /// When nothing was kept, or when the edit is no longer the one the last step left (changed on
    /// another Mac, or before there was a history), the photo as it is found is where it starts
    /// again, so there is always a step to go back to.
    public static func starting(_ kept: [EditHistoryEntry], at recipe: EditRecipe, date: Date = Date()) -> [EditHistoryEntry] {
        if let last = kept.last?.recipe, last == recipe || isUntouched(last) && isUntouched(recipe) {
            return kept
        }
        return kept + [EditHistoryEntry(name: recipe.isIdentity ? EditActionName.original : EditActionName.opened, date: date, recipe: recipe)]
    }

    /// True for a recipe that holds nothing at all. Two of them differ by the identifier of their
    /// one layer, drawn again whenever a photo without an edit is read: they are the same edit.
    private static func isUntouched(_ recipe: EditRecipe) -> Bool {
        var untouched = EditRecipe.identity
        guard recipe.layers.count == 1 else { return false }
        untouched.layers[0].id = recipe.layers[0].id
        return untouched == recipe
    }

    /// The steps with the ones that moved the same setting in a row made one, which says where the
    /// setting started and where it ended: a slider nudged five times is one line of the list, and
    /// one entry of the file. The step kept is the last one, the only state worth going back to.
    public static func merged(_ entries: [EditHistoryEntry]) -> [EditHistoryEntry] {
        var merged: [EditHistoryEntry] = []
        for var entry in entries {
            // The amounts must follow on: the same slider of another mask is another setting.
            if let values = entry.values, let last = merged.last, last.name == entry.name, let before = last.values, before.to == values.from {
                entry.values = .init(from: before.from, to: values.to)
                merged.removeLast()
            }
            merged.append(entry)
        }
        return merged
    }

    /// What is written of a history: merged, and no more than `keptCount` steps.
    public static func kept(_ entries: [EditHistoryEntry]) -> [EditHistoryEntry] {
        Array(merged(entries).suffix(keptCount))
    }
}
