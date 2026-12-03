import SwiftUI

/// The heart on a photo of the grid: filled on a favorite, empty on the photo under the pointer, and
/// a click makes it a favorite or no longer, as in Photos. Drawn as the thumbnail's other marks are,
/// white with a shadow, so it reads on any photo.
struct FavoriteHeartButton: View {
    let isFavorite: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Self.mark(isFavorite: isFavorite)
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isFavorite ? "Unfavorite" : "Favorite")
        .help(isFavorite ? "Unfavorite (.)" : "Favorite (.)")
    }

    /// The symbol alone, which the thumbnail shows where the cell draws no button.
    static func mark(isFavorite: Bool) -> Image {
        Image(systemName: isFavorite ? "heart.fill" : "heart")
    }
}

/// The toolbar's heart, next to Share and Rotate Left as in Photos: filled when the photo, or every
/// selected photo, is a favorite. Image › Favorite is the same command.
struct FavoriteToolbarButton: View {
    /// True when every photo it acts on is a favorite.
    let isFavorite: Bool
    let action: () -> Void

    var body: some View {
        Button(isFavorite ? "Unfavorite" : "Favorite", systemImage: isFavorite ? "heart.fill" : "heart", action: action)
            .help(isFavorite ? "Unfavorite (.)" : "Favorite (.)")
    }
}
