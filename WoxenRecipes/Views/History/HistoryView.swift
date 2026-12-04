import SwiftData
import SwiftUI

/// Hvad vi har lavet, dag for dag – nyeste først.
struct HistoryView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \CookEvent.date, order: .reverse) private var events: [CookEvent]
    @State private var showingLogMeal = false
    @State private var registeredCount = 0

    /// Hændelser, der stadig findes (en slettet hændelse må ikke læses).
    private var liveEvents: [CookEvent] {
        events.filter { !$0.isDeletedOrDetached }
    }

    var body: some View {
        NavigationStack {
            Group {
                if liveEvents.isEmpty {
                    emptyState
                } else {
                    historyList
                }
            }
            .navigationTitle("Historik")
            .navigationDestination(for: Recipe.self) { recipe in
                RecipeDetailView(recipe: recipe)
            }
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showingLogMeal = true
                    } label: {
                        Label("Registrér måltid", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showingLogMeal) {
                NavigationStack {
                    LogMealView { registeredCount += 1 }
                }
            }
            .sensoryFeedback(.success, trigger: registeredCount)
        }
    }

    // MARK: - Indhold

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Ingen historik endnu", systemImage: "calendar")
        } description: {
            Text("Tryk på \"Lavet i dag\" på en opskrift, så kommer måltidet her.")
        } actions: {
            Button("Registrér måltid") { showingLogMeal = true }
                .buttonStyle(.borderedProminent)
        }
    }

    private var historyList: some View {
        List {
            Section {
                Label {
                    Text(mealsLast30DaysText)
                        .font(.headline)
                        .fontDesign(.rounded)
                } icon: {
                    Image(systemName: "fork.knife")
                        .foregroundStyle(.tint)
                }
                .accessibilityElement(children: .combine)
            }

            ForEach(daySections) { section in
                Section {
                    ForEach(section.events) { event in
                        row(for: event)
                    }
                    .onDelete { offsets in
                        delete(offsets, in: section)
                    }
                } header: {
                    Text(title(for: section.day))
                        .fontDesign(.rounded)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func row(for event: CookEvent) -> some View {
        // Opskriften kan være slettet (lokalt eller fra den anden telefon) – læs den så ikke.
        if let recipe = event.recipe, !recipe.isDeletedOrDetached {
            NavigationLink(value: recipe) {
                HistoryRowView(title: recipe.title, tags: recipe.tags, isDeleted: false)
            }
        } else {
            HistoryRowView(title: "Slettet opskrift", tags: [], isDeleted: true)
        }
    }

    // MARK: - Gruppering

    private struct DaySection: Identifiable {
        let day: Date
        var events: [CookEvent]
        var id: Date { day }
    }

    /// `events` er allerede sorteret nyeste først, så dagene kommer i rigtig rækkefølge.
    private var daySections: [DaySection] {
        let calendar = Calendar.current
        var result: [DaySection] = []
        for event in liveEvents {
            let day = calendar.startOfDay(for: event.date)
            if let last = result.last, last.day == day {
                result[result.count - 1].events.append(event)
            } else {
                result.append(DaySection(day: day, events: [event]))
            }
        }
        return result
    }

    private func title(for day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "I dag" }
        if calendar.isDateInYesterday(day) { return "I går" }

        var style = Date.FormatStyle(locale: Locale(identifier: "da_DK"))
            .weekday(.wide)
            .day()
            .month(.wide)
        if !calendar.isDate(day, equalTo: .now, toGranularity: .year) {
            style = style.year()
        }
        let text = day.formatted(style)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private var mealsLast30DaysText: String {
        let cutoff = Calendar.current.date(byAdding: .day, value: -30, to: .now) ?? .now
        let count = liveEvents.filter { $0.date >= cutoff }.count
        return count == 1 ? "1 måltid de sidste 30 dage" : "\(count) måltider de sidste 30 dage"
    }

    // MARK: - Handlinger

    private func delete(_ offsets: IndexSet, in section: DaySection) {
        withAnimation(reduceMotion ? nil : .smooth) {
            for index in offsets {
                SyncService.shared.didDelete(cookEventID: section.events[index].id)
                context.delete(section.events[index])
            }
        }
    }
}

/// Én række i historikken: rettens navn og dens tags.
private struct HistoryRowView: View {
    let title: String
    let tags: [String]
    let isDeleted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .italic(isDeleted)
                .font(.headline)
                .foregroundStyle(isDeleted ? Color.secondary : Color.primary)
            if !tags.isEmpty {
                Text(tags.joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

#if DEBUG
#Preview {
    HistoryView()
        .modelContainer(SampleData.container)
}
#endif
