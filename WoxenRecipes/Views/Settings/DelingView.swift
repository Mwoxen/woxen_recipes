import SwiftUI

/// Fanen "Deling": iCloud-status, synkronisering og husstanden (invitation / forlad).
struct DelingView: View {
    @ObservedObject private var sync = SyncService.shared
    @State private var confirmingLeave = false

    var body: some View {
        NavigationStack {
            Form {
                statusSection
                syncSection
                if sync.role == .owner {
                    ownerSection
                } else {
                    participantSection
                }
            }
            .navigationTitle("Deling")
            .confirmationDialog("Forlad husstanden?", isPresented: $confirmingLeave, titleVisibility: .visible) {
                Button("Forlad husstanden", role: .destructive) {
                    Task { await sync.leaveHousehold() }
                }
                Button("Annuller", role: .cancel) {}
            } message: {
                Text("Opskrifterne bliver på din telefon, men I deler dem ikke længere.")
            }
        }
    }

    // MARK: Sektioner

    private var statusSection: some View {
        Section("Status") {
            LabeledContent("iCloud", value: sync.status.text)
            LabeledContent("Rolle", value: roleText)
            LabeledContent("Sidst synkroniseret", value: lastSyncText)
        }
    }

    private var syncSection: some View {
        Section {
            Button {
                Task { await sync.syncNow() }
            } label: {
                HStack {
                    Label("Synkroniser nu", systemImage: "arrow.triangle.2.circlepath")
                    Spacer()
                    if sync.isSyncing {
                        ProgressView()
                            .accessibilityLabel("Synkroniserer")
                    }
                }
            }
            .disabled(!isICloudReady || sync.isSyncing)
        } footer: {
            if let error = sync.syncError {
                ErrorText(error)
            } else {
                Text("Ændringer sendes automatisk, når der er net. Brug knappen, hvis noget mangler.")
            }
        }
    }

    private var ownerSection: some View {
        Section {
            Button {
                Task { await sync.presentInvite() }
            } label: {
                HStack {
                    Label("Inviter til husstanden", systemImage: "person.badge.plus")
                    Spacer()
                    if sync.isPreparingInvite {
                        ProgressView()
                            .accessibilityLabel("Forbereder invitation")
                    }
                }
            }
            .disabled(!isICloudReady || sync.isPreparingInvite)
        } header: {
            Text("Husstand")
        } footer: {
            if let error = sync.inviteError {
                ErrorText(error)
            } else {
                Text("Send en invitation, fx via Beskeder. Når den accepteres, deler I alle opskrifter og al historik. Her kan du også se, hvem der har adgang, eller stoppe delingen.")
            }
        }
    }

    private var participantSection: some View {
        Section {
            LabeledContent("Delt af", value: sync.householdOwnerName ?? "Ukendt")
            Button(role: .destructive) {
                confirmingLeave = true
            } label: {
                HStack {
                    Label("Forlad husstanden", systemImage: "rectangle.portrait.and.arrow.right")
                    Spacer()
                    if sync.isLeaving {
                        ProgressView()
                            .accessibilityLabel("Forlader husstanden")
                    }
                }
            }
            .disabled(sync.isLeaving)
        } header: {
            Text("Husstand")
        } footer: {
            if let error = sync.leaveError {
                ErrorText(error)
            } else {
                Text("Du deler opskrifter med husstanden. Ændringer, du laver, ses også på den anden telefon.")
            }
        }
    }

    // MARK: Tekster

    private var isICloudReady: Bool {
        sync.status == .available
    }

    private var roleText: String {
        switch sync.role {
        case .owner: return "Ejer"
        case .participant: return "Deltager"
        }
    }

    private var lastSyncText: String {
        guard let date = sync.lastSync else { return "Aldrig" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}

/// Fejltekst ved den handling, der fejlede. Ikon + tekst, så den ikke kun bæres af farve.
private struct ErrorText: View {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle.fill")
            .foregroundStyle(.red)
    }
}

#if DEBUG
#Preview {
    DelingView()
}
#endif
