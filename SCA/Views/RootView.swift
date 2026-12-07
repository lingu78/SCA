import CloudKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: CloudStore
    @AppStorage("displayName") private var displayName = ""

    var body: some View {
        Group {
            if displayName.isEmpty {
                WelcomeView()
            } else if store.accountStatus == .available {
                FeedView()
            } else if store.accountStatus == .couldNotDetermine {
                ProgressView("Kontrollerar iCloud …")
            } else {
                ICloudMissingView()
            }
        }
        .task {
            await store.refreshAccountStatus()
            await store.seedSchemaIfRequested()
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            Task { await store.refreshAccountStatus() }
        }
        .alert(
            "Något gick fel",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            ),
            actions: { Button("OK", role: .cancel) {} },
            message: { Text(store.errorMessage ?? "") }
        )
    }
}

private struct WelcomeView: View {
    @AppStorage("displayName") private var displayName = ""
    @State private var name = ""

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Text("Smile Camera Action")
                .font(.largeTitle.bold())
            Text("Ett foto om dagen, bara för dina vänner.")
                .foregroundStyle(.secondary)
            TextField("Ditt namn", text: $name)
                .textFieldStyle(.roundedBorder)
                .textContentType(.givenName)
                .submitLabel(.done)
                .padding(.horizontal, 40)
            Button("Fortsätt") {
                displayName = name.trimmingCharacters(in: .whitespaces)
            }
            .buttonStyle(.borderedProminent)
            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            Spacer()
            Text("Namnet sparas krypterat i varje inlägg och syns bara för dina vänner.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding()
        }
    }
}

private struct ICloudMissingView: View {
    @EnvironmentObject private var store: CloudStore

    var body: some View {
        ContentUnavailableView {
            Label("iCloud behövs", systemImage: "icloud.slash")
        } description: {
            Text("Logga in på iCloud i Inställningar och slå på iCloud Drive. Status: \(store.accountStatus.swedishDescription).")
        } actions: {
            Button("Försök igen") { Task { await store.refreshAccountStatus() } }
        }
    }
}
