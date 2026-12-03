import LibraryKit
import SwiftUI

/// Favorite, the rating and the flag in a menu, with the system's own items only. Favorite reads
/// Unfavorite once every photo acted on is one, as in Photos. Choosing the current flag again
/// clears it, as in the inspector; a rating is given even again, and Remove Rating clears it. Used
/// by the grid's and the editor's context menus and by the Image menu.
///
/// - In a context menu: Favorite; a Rating submenu (five ratings drawn as stars, Remove Rating);
///   then Pick, Reject and Remove Flag. What doesn't apply is left out: the flags where the library
///   stores none (Photos), Remove Flag when no photo has one.
/// - In the menu bar: Favorite, then Rating and Flag submenus, which stay in place, disabled when
///   there is nothing to act on, and hold the keys (period for Favorite, as in Photos; 1 to 5 and 0
///   to remove the rating; P, X and U). A key without a modifier only reaches the menu when no text
///   field took it.
///
/// The stars were a row of the system's palette in the context menu (as the Finder's tags), and a
/// row drawn by the app, filled up to the star under the pointer as Photos does, was tried before
/// that: see docs/PLAN.md.
struct DecisionMenuItems: View {
    /// Where the items are, which decides their form, what is left out and who holds the keys.
    enum Placement {
        case menuBar
        case contextMenu
    }

    let placement: Placement
    /// True when every photo acted on is a favorite; nil when they differ or there are too many to tell.
    let isFavorite: Bool?
    /// The rating of the photos acted on; nil when they differ.
    let rating: Int?
    let flag: ItemFlag?
    /// Some photo acted on has a rating, or a flag: Remove Rating and Remove Flag do something.
    let hasRating: Bool
    let hasFlag: Bool
    /// Nil where the library stores no favorite, or there is no photo to mark.
    let setFavorite: ((Bool) -> Void)?
    /// Nil where the library stores no rating, or there is no photo to rate.
    let setRating: ((Int) -> Void)?
    /// Nil where the library stores no flag, or there is no photo to flag.
    let setFlag: ((ItemFlag) -> Void)?

    var body: some View {
        switch placement {
        case .menuBar:
            favoriteButton
                .keyboardShortcut(".", modifiers: [])
                .disabled(setFavorite == nil)
            Menu("Rating") { ratingItems }
                .disabled(setRating == nil)
            Menu("Flag") { flagItems }
                .disabled(setFlag == nil)
        case .contextMenu:
            if setFavorite != nil {
                favoriteButton
            }
            if setRating != nil {
                Menu("Rating") { ratingItems }
            }
            if setFlag != nil {
                Divider()
                flagItems
            }
        }
    }

    /// Favorite, or Unfavorite when every photo acted on is one: a mixed selection becomes favorites.
    private var favoriteButton: some View {
        let isFavorite = isFavorite == true
        return Button(isFavorite ? "Unfavorite" : "Favorite") { setFavorite?(!isFavorite) }
    }

    /// The five ratings, checked at the current one, then Remove Rating, disabled without a rating
    /// to remove. The keys are the menu bar's alone, as for the flags.
    @ViewBuilder
    private var ratingItems: some View {
        // A rating is given even again: choosing 3 twice, or pressing 3 twice, doesn't clear it; Remove Rating does.
        ForEach(1 ... 5, id: \.self) { stars in
            Toggle(Self.starsTitle(stars), isOn: Binding(get: { rating == stars }, set: { _ in setRating?(stars) }))
                .keyboardShortcut(placement == .menuBar ? KeyboardShortcut(KeyEquivalent(Character("\(stars)")), modifiers: []) : nil)
        }
        Divider()
        Button("Remove Rating") { setRating?(0) }
            .keyboardShortcut(placement == .menuBar ? KeyboardShortcut("0", modifiers: []) : nil)
            .disabled(!hasRating)
    }

    @ViewBuilder
    private var flagItems: some View {
        flagToggle(.picked, title: "Pick", key: "p")
        flagToggle(.rejected, title: "Reject", key: "x")
        if hasFlag || placement == .menuBar {
            if placement == .menuBar {
                Divider()
            }
            Button("Remove Flag") { setFlag?(.none) }
                .keyboardShortcut(placement == .menuBar ? KeyboardShortcut("u", modifiers: []) : nil)
                .disabled(!hasFlag)
        }
    }

    private func flagToggle(_ value: ItemFlag, title: LocalizedStringKey, key: KeyEquivalent) -> some View {
        Toggle(title, isOn: Binding(get: { flag == value }, set: { _ in setFlag?(flag == value ? .none : value) }))
            .keyboardShortcut(placement == .menuBar ? KeyboardShortcut(key, modifiers: []) : nil)
    }

    /// The rating drawn as text, five stars filled up to it: "★★★☆☆". The same width for every
    /// rating, so the items read as a scale. VoiceOver reads the characters: an accessibility label
    /// on the toggle doesn't reach the menu item (checked by a probe).
    private static func starsTitle(_ stars: Int) -> String {
        String(repeating: "★", count: stars) + String(repeating: "☆", count: 5 - stars)
    }
}
