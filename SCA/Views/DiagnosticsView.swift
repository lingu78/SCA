import SwiftUI

/// Visar vad som hänt mot CloudKit, så att det går att felsöka prototypen
/// utan Xcode-konsolen.
struct DiagnosticsView: View {
    @EnvironmentObject private var store: CloudStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("displayName") private var displayName = ""

    var body: some View {
        NavigationStack {
            List {
                Section("Översikt") {
                    row("Namn", displayName)
                    row("iCloud", store.accountStatus.swedishDescription)
                    row("Container", store.container.containerIdentifier ?? "?")
                    row("Vänners zoner", "\(store.friendZoneCount)")
                    row("Inlägg i flödet", "\(store.posts.count)")
                    row("Krypteringstest OK", "\(okCount) av \(store.posts.count)")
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

    private var okCount: Int {
        store.posts.filter { if case .ok = $0.encryption { return true } else { return false } }.count
    }

    private var logText: String {
        store.log.map { "\($0.date.formatted(date: .omitted, time: .standard)) \($0.text)" }.joined(separator: "\n")
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(value).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
        }
    }
}
