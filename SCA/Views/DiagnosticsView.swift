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
                Section("Overview") {
                    row("Version", AppConfig.versionText)
                    row(verbatim: "iOS", "\(UIDevice.current.systemVersion) · \(AppConfig.deviceModel)")
                    row("Name", displayName)
                    row(verbatim: "iCloud", store.accountStatus.displayText)
                    row(verbatim: "Container", store.container.containerIdentifier ?? "?")
                    row("Friends' zones", "\(store.friendZoneCount)")
                    row("Posts in feed", "\(store.posts.count)")
                    row("Encryption check OK", String(localized: "\(okCount) of \(store.posts.count)"))
                    row("Next deletion", store.nextCleanup?.formatted(date: .abbreviated, time: .shortened) ?? "–")
                }
                Section("Action!") {
                    row("Notifications", notificationStatus)
                    row("So far today", passedToday.isEmpty ? "–" : passedToday)
                    #if DEBUG
                    // Kommande tider syns bara i utvecklarbyggen, så att ingen
                    // kan kika och vara redo när det är poäng på spel.
                    row("Next", signals.nextSignal?.formatted(date: .abbreviated, time: .shortened) ?? "–")
                    #endif
                    row("Scheduled notifications", "\(signals.pendingCount)")
                }
                Section {
                    Toggle("Notify when a friend shares", isOn: $notifyFriendPosts)
                    row("Push from iCloud", pushStatus)
                    row("Last push", friendPosts.lastPush?.formatted(date: .abbreviated, time: .shortened) ?? "–")
                    row("Last notification", friendPosts.lastAlert ?? "–")
                } header: {
                    Text("Friends' photos")
                } footer: {
                    Text("The notification won't arrive if the app has been force quit in the app switcher or if Background App Refresh is turned off. The photos still show up when you open the app.")
                }
                Section("Log") {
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
            .navigationTitle("Diagnostics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    ShareLink(item: logText) { Image(systemName: "square.and.arrow.up") }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var notificationStatus: String {
        switch signals.authorization {
        case .authorized: String(localized: "On", comment: "Notifications are on")
        case .provisional, .ephemeral: String(localized: "Delivered quietly", comment: "Notifications are delivered quietly")
        case .denied: String(localized: "Off", comment: "Notifications are off")
        case .notDetermined: String(localized: "Not asked yet", comment: "The app hasn't asked for notification permission yet")
        @unknown default: String(localized: "unknown", comment: "Status that can't be determined")
        }
    }

    private var pushStatus: String {
        switch friendPosts.pushState {
        case .waiting: String(localized: "Waiting", comment: "Push from iCloud: the app is waiting for iOS to register for push")
        case .registered: friendPosts.subscribed
            ? String(localized: "Active", comment: "Push from iCloud is set up and working")
            : String(localized: "Registered", comment: "Push from iCloud: registered with iOS, but not yet subscribed in iCloud")
        case .failed: String(localized: "Not working (see the log)", comment: "Push from iCloud has failed; the log below explains why")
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

    private func row(_ title: LocalizedStringKey, _ value: String) -> some View {
        row(Text(title), value)
    }

    /// Rad vars rubrik är samma på alla språk, t.ex. "iOS".
    private func row(verbatim title: String, _ value: String) -> some View {
        row(Text(verbatim: title), value)
    }

    private func row(_ title: Text, _ value: String) -> some View {
        HStack {
            title
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}
