import CryptoKit
import Foundation

/// Räknar fram dagens "ta en bild nu"-tider.
///
/// Varje enhet räknar fram exakt samma tider ur datumet och en gemensam
/// gruppnyckel, så hela gruppen får signalen samtidigt utan egen server.
/// Antalet signaler per dag (2–4) bestäms på samma sätt.
struct PhotoSignalSchedule {
    /// Tidigaste och senaste signal, i minuter efter midnatt lokal tid.
    static let windowStart = 7 * 60   // 07:00
    static let windowEnd = 21 * 60    // 21:00
    static let minSignals = 2
    static let maxSignals = 4
    /// Minsta avstånd mellan två signaler samma dag.
    static let minGapMinutes = 30
    /// Så länge efter signalen räknas en bild som tagen i tid.
    static let onTimeSeconds: TimeInterval = 5 * 60

    let groupKey: Data
    /// Alltid den gregorianska kalendern, med telefonens tidszon. Annars får
    /// en telefon inställd på t.ex. buddhistisk eller japansk kalender ett
    /// annat årtal i nyckeln och därmed andra tider än resten av gruppen.
    var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    /// Tiderna för en viss dag, sorterade, i enhetens lokala tidszon.
    func signals(on day: Date) -> [Date] {
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        guard let year = parts.year, let month = parts.month, let dayOfMonth = parts.day,
              let midnight = calendar.date(from: DateComponents(year: year, month: month, day: dayOfMonth))
        else { return [] }

        return Self.minuteOffsets(groupKey: groupKey, year: year, month: month, day: dayOfMonth).compactMap { minute in
            calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: midnight)
        }
    }

    /// Alla signaler från och med `start` och `days` dagar framåt.
    func upcomingSignals(from start: Date, days: Int) -> [Date] {
        let today = calendar.startOfDay(for: start)
        return (0..<days).flatMap { offset -> [Date] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return [] }
            return signals(on: day)
        }
        .filter { $0 > start }
    }

    /// Senaste signalen före `date` samma dag, eller nil om dagens första
    /// signal inte gått än.
    func latestSignal(atOrBefore date: Date) -> Date? {
        signals(on: date).last { $0 <= date }
    }

    /// Hur långt efter senaste signalen en bild togs. Nil om den togs
    /// före dagens första signal.
    func lateness(of date: Date) -> TimeInterval? {
        latestSignal(atOrBefore: date).map { date.timeIntervalSince($0) }
    }

    /// Minuter efter midnatt för dagens signaler. Ren funktion så att den går att testa.
    ///
    /// Fönstret delas i lika stora fack, en signal per fack, så att signalerna
    /// sprids över dagen och aldrig hamnar närmare än `minGapMinutes`.
    static func minuteOffsets(groupKey: Data, year: Int, month: Int, day: Int) -> [Int] {
        let label = String(format: "sca-signal-%04d-%02d-%02d", year, month, day)
        let mac = HMAC<SHA256>.authenticationCode(for: Data(label.utf8), using: SymmetricKey(data: groupKey))
        let bytes = Array(mac)

        let count = minSignals + Int(bytes[0]) % (maxSignals - minSignals + 1)
        let slot = (windowEnd - windowStart) / count
        let usable = slot - minGapMinutes

        return (0..<count).map { index in
            // Två byte per signal ger jämn fördelning inom facket.
            let random = Int(bytes[1 + index * 2]) << 8 | Int(bytes[2 + index * 2])
            return windowStart + index * slot + random % usable
        }
    }
}
