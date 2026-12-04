import SwiftUI

/// Pladsholder – erstattes i fase 5.
struct SuggestionsView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Forslag kommer snart", systemImage: "lightbulb")
                .navigationTitle("Forslag")
        }
    }
}
