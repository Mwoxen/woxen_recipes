import SwiftUI

/// Pladsholder – erstattes i fase 3.
struct HistoryView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView("Ingen historik endnu", systemImage: "calendar")
                .navigationTitle("Historik")
        }
    }
}
