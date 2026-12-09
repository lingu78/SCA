import Foundation
import UserNotifications

/// Lägger upp lokala notiser för de kommande dagarnas bildsignaler.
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
    var schedule: PhotoSignalSchedule { PhotoSignalSchedule(groupKey: AppConfig.signalGroupKey) }

    /// Dagens signaltider, för visning i appen.
    var todaysSignals: [Date] {
        if let demo = DemoMode.signals { return demo }
        return schedule.signals(on: .now)
    }

    /// Nästa signal som inte passerat än.
    var nextSignal: Date? {
        if DemoMode.signals != nil { return todaysSignals.first { $0 > .now } }
        return schedule.upcomingSignals(from: .now, days: 2).first
    }

    /// Hur långt efter sin signal en bild togs (nil = före dagens första signal).
    func lateness(of date: Date) -> TimeInterval? {
        if let demo = DemoMode.signals, Calendar.current.isDateInToday(date) {
            return demo.last { $0 <= date }.map { date.timeIntervalSince($0) }
        }
        return schedule.lateness(of: date)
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
        for date in signals {
            let content = UNMutableNotificationContent()
            content.title = "Dags för en bild! 📸"
            content.body = "Alla tar en bild just nu. Visa vad du gör."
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
