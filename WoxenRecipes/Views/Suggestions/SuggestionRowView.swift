import SwiftUI

/// Indholdet af ét forslag: titel, tid, tags og begrundelser.
/// Læses af VoiceOver som én samlet ting.
struct SuggestionRowView: View {
    let recipe: Recipe
    let reasons: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(recipe.title)
                    .font(.headline)
                    .fontDesign(.rounded)
                if recipe.isFavorite {
                    Image(systemName: "star.fill")
                        .foregroundStyle(.tint)
                        .imageScale(.small)
                        .accessibilityLabel("Favorit")
                }
            }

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
            .font(.subheadline)
            .foregroundStyle(.secondary)

            if !reasons.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(reasons, id: \.self) { reason in
                        Label(reason, systemImage: "checkmark")
                            .labelStyle(ReasonLabelStyle())
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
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

/// Ikon og tekst topjusteret, så lange begrundelser ombrydes pænt.
private struct ReasonLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            configuration.icon
                .foregroundStyle(.tint)
                .imageScale(.small)
                .accessibilityHidden(true)
            configuration.title
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
