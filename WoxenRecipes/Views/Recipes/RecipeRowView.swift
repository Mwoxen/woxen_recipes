import SwiftUI

struct RecipeRowView: View {
    let recipe: Recipe

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(recipe.title)
                    .font(.headline)
                if recipe.isFavorite {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.tint)
                        .imageScale(.small)
                        .accessibilityLabel("Favorit")
                }
            }
            // Ved store tekststørrelser lægges tid og tags under hinanden i stedet for at blive klippet.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    timeLabel
                    tagsText
                }
                VStack(alignment: .leading, spacing: 2) {
                    timeLabel
                    tagsText
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private var timeLabel: some View {
        Label("\(recipe.totalMinutes) min", systemImage: "clock")
    }

    @ViewBuilder
    private var tagsText: some View {
        if !recipe.tags.isEmpty {
            Text(recipe.tags.joined(separator: " · "))
        }
    }
}
