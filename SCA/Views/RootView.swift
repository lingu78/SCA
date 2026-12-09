import CloudKit
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: CloudStore
    @AppStorage("displayName") private var displayName = ""

    var body: some View {
        ZStack {
            AmbientBackground()
            if displayName.isEmpty {
                WelcomeView()
                    .transition(.opacity)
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
    @State private var appeared = false
    @FocusState private var nameFocused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                hero
                    .padding(.top, 24)
                VStack(spacing: 10) {
                    Wordmark(size: 44)
                    Text("Ett ärligt ögonblick, flera gånger om dagen.\nBara för dina närmaste.")
                        .font(.title3)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondaryText)
                }
                features
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .scaSoftScrollEdges()
        .safeAreaInset(edge: .bottom) {
            form
                .frame(maxWidth: .infinity)
                .background(alignment: .top) {
                    // Tonar ut innehållet bakom formuläret så att texten inte krockar.
                    LinearGradient(
                        stops: [
                            .init(color: Theme.background.opacity(0), location: 0),
                            .init(color: Theme.background.opacity(0.92), location: 0.18),
                            .init(color: Theme.background, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                    .padding(.top, -28)
                    .ignoresSafeArea(edges: .bottom)
                }
        }
        .onAppear {
            withAnimation(.spring(duration: 0.9, bounce: 0.35).delay(0.1)) { appeared = true }
        }
    }

    /// Två bildkort som lutar mot varandra, som en förhandsvisning av flödet.
    private var hero: some View {
        ZStack {
            heroCard(colors: [Theme.violet, Theme.coral], icon: "mountain.2.fill")
                .rotationEffect(.degrees(appeared ? -9 : 0))
                .offset(x: appeared ? -54 : 0, y: appeared ? 8 : 0)
            heroCard(colors: [Theme.accent, Theme.coral], icon: "face.smiling.inverse")
                .rotationEffect(.degrees(appeared ? 7 : 0))
                .offset(x: appeared ? 54 : 0, y: appeared ? -6 : 0)
            Image(systemName: "bolt.fill")
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 56, height: 56)
                .scaGlass(in: Circle(), tint: Theme.coral.opacity(0.6))
                .offset(y: 96)
                .scaleEffect(appeared ? 1 : 0.4)
                .opacity(appeared ? 1 : 0)
        }
        .frame(height: 250)
        .accessibilityHidden(true)
    }

    private func heroCard(colors: [Color], icon: String) -> some View {
        RoundedRectangle(cornerRadius: 30, style: .continuous)
            .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: 150, height: 200)
            .overlay(
                Image(systemName: icon)
                    .font(.system(size: 54, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
            )
            .overlay(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(.black.opacity(0.35))
                    .frame(width: 44, height: 58)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.7), lineWidth: 2))
                    .padding(12)
            }
            .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
    }

    private var features: some View {
        GlassGroup(spacing: 10) {
            VStack(spacing: 10) {
                feature("bolt.fill", "Action! 2–4 gånger om dagen", "Alla får notisen samtidigt, på slumpade tider mellan 7 och 21.")
                feature("trophy.fill", "Poäng för snabbhet", "100 p om du tar bilden inom en minut, sedan sjunker det. Dagens topplista visar vem som är snabbast.")
                feature("camera.on.rectangle.fill", "Fram och bak på en gång", "Båda kamerorna, inga filter, ingen andra chans att fixa till.")
                feature("lock.fill", "Bara ni", "Krypterat i er egen iCloud. Ingen server, ingen reklam, inga följare.")
                feature("hourglass", "Borta efter ett dygn", "Bilderna raderas efter 24 timmar. Dina egna kan du radera när du vill.")
            }
        }
    }

    private func feature(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.gradient)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .scaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private var form: some View {
        VStack(spacing: 12) {
            ThemedTextField(placeholder: "Vad heter du?", text: $name)
                .textContentType(.givenName)
                .submitLabel(.done)
                .focused($nameFocused)
                .onSubmit(save)
            Button(action: save) {
                Text("Kom igång")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .scaPrimaryButton()
            .disabled(trimmed.isEmpty)
            Text("Namnet sparas krypterat och syns bara för vänner du bjuder in.")
                .font(.caption)
                .foregroundStyle(Theme.tertiaryText)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: 520)
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        withAnimation(.spring(duration: 0.5)) { displayName = trimmed }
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
            Button { Task { await store.refreshAccountStatus() } } label: {
                Text("Försök igen").frame(maxWidth: 200)
            }
            .scaSecondaryButton()
        }
        .padding(32)
        .scaGlass(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
        .padding(24)
    }
}
