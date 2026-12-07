import CloudKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: CloudStore
    @AppStorage("displayName") private var displayName = ""

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            if displayName.isEmpty {
                WelcomeView()
            } else if store.accountStatus == .available {
                FeedView()
            } else if store.accountStatus == .couldNotDetermine {
                ProgressView().tint(.white)
            } else {
                ICloudMissingView()
            }
        }
        .overlay(alignment: .top) {
            if let message = store.errorMessage {
                ErrorToast(message: message) {
                    withAnimation { store.errorMessage = nil }
                }
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.35), value: store.errorMessage)
        .preferredColorScheme(.dark)
        .tint(Theme.accent)
        .task {
            await store.refreshAccountStatus()
            await store.seedSchemaIfRequested()
        }
        .onReceive(NotificationCenter.default.publisher(for: .CKAccountChanged)) { _ in
            Task { await store.refreshAccountStatus() }
        }
    }
}

private struct WelcomeView: View {
    @AppStorage("displayName") private var displayName = ""
    @State private var name = ""

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Theme.gradient)
                .frame(width: 104, height: 104)
                .overlay(
                    Image(systemName: "camera.on.rectangle.fill")
                        .font(.system(size: 44, weight: .semibold))
                        .foregroundStyle(.black)
                )
            VStack(spacing: 10) {
                Wordmark(size: 40)
                Text("Ett ärligt foto om dagen.\nBara för dina vänner.")
                    .font(.title3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            VStack(spacing: 14) {
                ThemedTextField(placeholder: "Vad heter du?", text: $name)
                    .textContentType(.givenName)
                    .submitLabel(.done)
                    .onSubmit(save)
                Button("Kom igång", action: save)
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(trimmed.isEmpty)
                    .opacity(trimmed.isEmpty ? 0.5 : 1)
                Text("Namnet sparas krypterat i dina inlägg och syns bara för vänner du bjuder in.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        displayName = trimmed
    }
}

private struct ICloudMissingView: View {
    @EnvironmentObject private var store: CloudStore

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "icloud.slash")
                .font(.system(size: 56))
                .foregroundStyle(Theme.gradient)
            Text("iCloud behövs")
                .font(.title2.bold())
                .foregroundStyle(.white)
            Text("Bilderna sparas i din egen iCloud. Logga in i Inställningar och slå på iCloud Drive.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button("Försök igen") { Task { await store.refreshAccountStatus() } }
                .buttonStyle(SecondaryButtonStyle())
                .frame(maxWidth: 220)
        }
        .padding(32)
    }
}
