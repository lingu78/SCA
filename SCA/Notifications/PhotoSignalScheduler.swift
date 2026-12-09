import Foundation
import UserNotifications

/// Lägger upp lokala notiser för de kommande dagarnas bildsignaler. I appen
/// heter en bildsignal "Action!".
///
/// Notiserna är lokala (ingen server behövs). iOS tillåter högst 64 väntande
/// notiser per app, så vi lägger upp 14 dagar framåt (högst 56 st) och
/// fyller på varje gång appen öppnas.
@MainActor
final class PhotoSignalScheduler: NSObject, ObservableObject {
    static let shared = PhotoSignalScheduler()

    static let daysAhead = 14
    nonisolated private static let identifierPrefix = "sca.signal."

    /// Sätts när användaren trycker på en notis, så att kameran öppnas.
    @Published var openCameraRequested = false
    @Published private(set) var authorization: UNAuthorizationStatus = .notDetermined
    @Published private(set) var pendingCount = 0

    private let center = UNUserNotificationCenter.current()
    nonisolated var schedule: PhotoSignalSchedule { PhotoSignalSchedule(groupKey: AppConfig.signalGroupKey) }

    /// Dagens signaltider, för visning i appen.
    var todaysSignals: [Date] { actions(on: .now) }

    /// En viss dags signaltider. I demoläget är dagens tider påhittade.
    nonisolated func actions(on day: Date) -> [Date] {
        if let demo = DemoMode.signals, Calendar.current.isDateInToday(day) { return demo }
        return schedule.signals(on: day)
    }

    /// Nästa signal som inte passerat än.
    var nextSignal: Date? {
        if DemoMode.signals != nil { return todaysSignals.first { $0 > .now } }
        return schedule.upcomingSignals(from: .now, days: 2).first
    }

    /// Senaste signalen idag som redan gått.
    func latestSignal(before date: Date = .now) -> Date? {
        todaysSignals.last { $0 <= date }
    }

    func activate() {
        center.delegate = self
    }

    /// Frågar om lov (första gången) och lägger om alla kommande notiser.
    func refresh() async {
        if DemoMode.isOn { return }
        var settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
            settings = await center.notificationSettings()
        }
        authorization = settings.authorizationStatus

        let pending = await center.pendingNotificationRequests()
        let old = pending.map(\.identifier).filter { $0.hasPrefix(Self.identifierPrefix) }
        center.removePendingNotificationRequests(withIdentifiers: old)

        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            pendingCount = 0
            return
        }

        let calendar = Calendar.current
        let signals = schedule.upcomingSignals(from: .now, days: Self.daysAhead)
        // Texten får telefonens språk när notiserna läggs upp. Byts språket
        // läggs de om nästa gång appen öppnas, eftersom iOS startar om appen.
        let body = String(localized: "Everyone's taking a photo now. Make it within a minute for the full \(ActionScore.fullPoints) points.")
        for date in signals {
            let content = UNMutableNotificationContent()
            content.title = "Action! 🎬"
            content.body = body
            content.sound = .default
            content.interruptionLevel = .active

            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            let id = Self.identifierPrefix + String(Int(date.timeIntervalSince1970))
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
        }
        pendingCount = signals.count
    }
}

extension PhotoSignalScheduler: UNUserNotificationCenterDelegate {
    /// Visa notisen även när appen är öppen.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// Tryck på notisen öppnar kameran direkt.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.notification.request.identifier.hasPrefix(Self.identifierPrefix) else { return }
        await MainActor.run { self.openCameraRequested = true }
    }
}
