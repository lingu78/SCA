import SwiftUI

/// Visar vad som hänt mot CloudKit, så att det går att felsöka prototypen
/// utan Xcode-konsolen.
struct DiagnosticsView: View {
    @EnvironmentObject private var store: CloudStore
    @EnvironmentObject private var signals: PhotoSignalScheduler
    @ObservedObject private var friendPosts = FriendPostNotifier.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("displayName") private var displayName = ""
    @AppStorage(FriendPostNotifier.enabledKey) private var notifyFriendPosts = true

    var body: some View {
        NavigationStack {
            List {
                Section("Översikt") {
                    row("Version", AppConfig.versionText)
                    row("iOS", "\(UIDevice.current.systemVersion) · \(AppConfig.deviceModel)")
                    row("Namn", displayName)
                    row("iCloud", store.accountStatus.swedishDescription)
                    row("Container", store.container.containerIdentifier ?? "?")
                    row("Vänners zoner", "\(store.friendZoneCount)")
                    row("Inlägg i flödet", "\(store.posts.count)")
                    row("Krypteringstest OK", "\(okCount) av \(store.posts.count)")
                    row("Nästa radering", store.nextCleanup?.formatted(date: .abbreviated, time: .shortened) ?? "–")
                }
                Section("Action!") {
                    row("Notiser", notificationStatus)
                    row("Hittills idag", passedToday.isEmpty ? "–" : passedToday)
                    #if DEBUG
                    // Kommande tider syns bara i utvecklarbyggen, så att ingen
                    // kan kika och vara redo när det är poäng på spel.
                    row("Nästa", signals.nextSignal?.formatted(date: .abbreviated, time: .shortened) ?? "–")
                    #endif
                    row("Upplagda notiser", "\(signals.pendingCount)")
                }
                Section {
                    Toggle("Notis när en vän delar", isOn: $notifyFriendPosts)
                    row("Push från iCloud", pushStatus)
                    row("Senaste push", friendPosts.lastPush?.formatted(date: .abbreviated, time: .shortened) ?? "–")
                    row("Senaste notis", friendPosts.lastAlert ?? "–")
                } header: {
                    Text("Vänners bilder")
                } footer: {
                    Text("Notisen kommer inte fram om appen har tvångsstängts i appväxlaren eller om Uppdatera appar i bakgrunden är avstängt. Bilderna syns ändå när du öppnar appen.")
                }
                Section("Logg") {
                    ForEach(store.log.reversed()) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.date, format: .dateTime.hour().minute().second())
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(line.text)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }
            }
            .navigationTitle("Diagnostik")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: logText) { Image(systemName: "square.and.arrow.up") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Klar") { dismiss() }
                }
            }
        }
    }

    private var notificationStatus: String {
        switch signals.authorization {
        case .authorized: "Påslagna"
        case .provisional, .ephemeral: "Tysta"
        case .denied: "Avstängda"
        case .notDetermined: "Inte frågat än"
        @unknown default: "Okänt"
        }
    }

    private var pushStatus: String {
        switch friendPosts.pushState {
        case .waiting: "Väntar"
        case .registered: friendPosts.subscribed ? "På" : "Registrerad"
        case .failed: "Fungerar inte (se loggen)"
        }
    }

    private var passedToday: String {
        signals.todaysSignals
            .filter { $0 <= .now }
            .map { $0.formatted(date: .omitted, time: .shortened) }
            .joined(separator: ", ")
    }

    private var okCount: Int {
        store.posts.filter { if case .ok = $0.encryption { return true } else { return false } }.count
    }

    /// Loggen att dela, med vilket bygge och vilken telefon den kommer från.
    private var logText: String {
        let header = "SCA \(AppConfig.versionText), iOS \(UIDevice.current.systemVersion), \(AppConfig.deviceModel)"
        let lines = store.log.map { "\($0.date.formatted(date: .omitted, time: .standard)) \($0.text)" }
        return ([header] + lines).joined(separator: "\n")
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}
