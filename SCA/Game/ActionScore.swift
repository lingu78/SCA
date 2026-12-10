import Foundation

/// Poäng för hur snabbt bilden tas efter Action!.
///
/// Action! är appens namn på bildsignalen: notisen som hela gruppen får
/// samtidigt (se `PhotoSignalSchedule`). Varje app räknar själv ut allas
/// poäng ur bildernas tider och dagens Action!-tider, som alla appar räknar
/// fram likadant. Ingen server behövs och inga nya fält i iCloud.
///
/// Ren logik utan UIKit och CloudKit, så att den går att testa med
/// `scripts/test-scoring.sh`.
enum ActionScore {
    /// Full pott om bilden tas inom en minut efter Action!.
    static let fullPoints = 100
    static let fullPointsWindow: TimeInterval = 60
    /// Därefter en poäng mindre var sjätte sekund, alltså 10 p i minuten,
    static let secondsPerPoint: TimeInterval = 6
    /// ner till golvet. En sen bild är bättre än ingen bild.
    static let minimumPoints = 10
    /// När poängen når golvet: 10 minuter efter Action!.
    static let decayEnd: TimeInterval = fullPointsWindow + Double(fullPoints - minimumPoints) * secondsPerPoint

    /// Bildens tid sätts av telefonen, och telefonens klocka går att ställa
    /// om. Uppladdningstiden sätts av iCloud. En bild räknas därför som tagen
    /// högst så här långt före uppladdningen. Det räcker för att skriva en
    /// bildtext, men inte för att fuska med klockan.
    static let uploadGrace: TimeInterval = 2 * 60

    /// Poäng för en bild tagen `delay` sekunder efter Action!.
    static func points(delay: TimeInterval) -> Int {
        guard delay >= 0 else { return 0 }
        guard delay >= fullPointsWindow else { return fullPoints }
        let lost = Int(((delay - fullPointsWindow) / secondsPerPoint).rounded(.down))
        return max(minimumPoints, fullPoints - lost)
    }

    /// Tiden som poängen räknas från.
    static func scoredTime(takenAt: Date, uploadedAt: Date?) -> Date {
        guard let uploadedAt else { return takenAt }
        return max(takenAt, uploadedAt.addingTimeInterval(-uploadGrace))
    }

    /// Vilken Action! en bild tagen vid `time` svarar på, och poängen.
    /// Nil om bilden togs före dagens första Action!.
    static func result(at time: Date, actions: [Date]) -> Result? {
        guard let action = actions.last(where: { $0 <= time }) else { return nil }
        let delay = time.timeIntervalSince(action)
        return Result(action: action, delay: delay, points: points(delay: delay))
    }

    /// Bilderna som ger poäng, med sina resultat, per bild-id. Bara den
    /// snabbaste bilden per person och Action! räknas. Övriga bilder, och
    /// bilder tagna före dagens första Action!, finns inte med i svaret.
    static func countedResults(of plays: [Play], actionsOn: (Date) -> [Date]) -> [String: Result] {
        var best: [String: (id: String, result: Result)] = [:]
        for play in plays {
            let time = play.scoredTime
            guard let result = result(at: time, actions: actionsOn(time)) else { continue }
            let key = "\(play.player)|\(result.action.timeIntervalSince1970)"
            if let current = best[key],
               current.result.delay < result.delay
                || (current.result.delay == result.delay && current.id < play.id) {
                continue
            }
            best[key] = (play.id, result)
        }
        var counted: [String: Result] = [:]
        for entry in best.values { counted[entry.id] = entry.result }
        return counted
    }

    /// "0:41", "9:05", "27 min", "1 h 5 min".
    static func delayText(_ delay: TimeInterval) -> String {
        let seconds = max(0, Int(delay))
        if seconds < 600 { return String(format: "%d:%02d", seconds / 60, seconds % 60) }
        let minutes = seconds / 60
        if minutes < 60 { return String(localized: "\(minutes) min") }
        return minutes % 60 == 0
            ? String(localized: "\(minutes / 60) h")
            : String(localized: "\(minutes / 60) h \(minutes % 60) min")
    }

    /// Samma tid som text för VoiceOver: "41 sekunder", "2 minuter, 10 sekunder".
    static func spokenDelay(_ delay: TimeInterval) -> String {
        let seconds = max(0, Int(delay))
        let allowed: Set<Duration.UnitsFormatStyle.Unit> = seconds < 600 ? [.minutes, .seconds] : [.hours, .minutes]
        return Duration.seconds(seconds).formatted(.units(allowed: allowed, width: .wide))
    }

    struct Result: Equatable {
        /// Den Action! som bilden svarar på.
        let action: Date
        /// Sekunder från Action! till bilden.
        let delay: TimeInterval
        let points: Int

        var isOnTime: Bool { delay <= PhotoSignalSchedule.onTimeSeconds }
    }

    /// En bild, med det som behövs för att räkna poäng.
    struct Play {
        let id: String
        /// Vem som tog bilden. Samma för alla personens bilder.
        let player: String
        let name: String
        let isMe: Bool
        let takenAt: Date
        /// När iCloud tog emot bilden. Nil om det inte är känt.
        let uploadedAt: Date?

        var scoredTime: Date { ActionScore.scoredTime(takenAt: takenAt, uploadedAt: uploadedAt) }
    }
}

/// Dagens topplista. Börjar om varje dag.
struct DailyScoreboard {
    /// Dagens Action! som redan gått, äldst först.
    let actions: [Date]
    /// Du, vännerna som delar med dig och alla som tagit en bild idag, bäst först.
    let entries: [Entry]

    struct Entry: Identifiable {
        let id: String
        let name: String
        let isMe: Bool
        /// Resultat per Action! i samma ordning som `actions`. Nil = ingen bild.
        let results: [ActionScore.Result?]
        let points: Int
        /// Placering bland dem som har poäng. Lika poäng ger samma placering.
        var rank: Int?

        var answered: Int { results.compactMap { $0 }.count }
        /// Snabbaste svaret idag. Avgör ordningen vid lika poäng.
        var fastest: TimeInterval? { results.compactMap { $0?.delay }.min() }
    }

    var me: Entry? { entries.first(where: \.isMe) }

    /// - Parameters:
    ///   - plays: bilderna i flödet. Bara dagens räknas.
    ///   - counted: resultat från `ActionScore.countedResults`.
    ///   - todaysActions: alla dagens Action!-tider, även kommande.
    ///   - me: ditt id i `plays` och ditt namn. Du är alltid med i listan.
    ///   - friends: vänner som delar med dig. De är med även utan bild idag,
    ///     med 0 poäng. Namnet i en bild från idag går före.
    init(
        plays: [ActionScore.Play],
        counted: [String: ActionScore.Result],
        todaysActions: [Date],
        me: (id: String, name: String),
        friends: [(id: String, name: String)] = [],
        now: Date,
        calendar: Calendar = .current
    ) {
        let passed = todaysActions.filter { $0 <= now }.sorted()
        actions = passed

        var names: [String: (name: String, isMe: Bool, latest: Date)] = [:]
        var results: [String: [ActionScore.Result?]] = [:]
        for friend in friends where friend.id != me.id {
            names[friend.id] = (friend.name, false, .distantPast)
            results[friend.id] = Array(repeating: nil, count: passed.count)
        }
        names[me.id] = (me.name, true, .distantFuture)
        results[me.id] = Array(repeating: nil, count: passed.count)
        for play in plays where calendar.isDate(play.takenAt, inSameDayAs: now) {
            // Senaste bildens namn gäller, om någon bytt namn under dagen.
            if names[play.player].map({ play.takenAt > $0.latest }) ?? true {
                names[play.player] = (play.name, play.isMe, play.takenAt)
            }
            if results[play.player] == nil {
                results[play.player] = Array(repeating: nil, count: passed.count)
            }
            if let result = counted[play.id], let index = passed.firstIndex(of: result.action) {
                results[play.player]?[index] = result
            }
        }

        var entries = names.map { id, info in
            let playerResults = results[id] ?? []
            return Entry(
                id: id,
                name: info.name,
                isMe: info.isMe,
                results: playerResults,
                points: playerResults.compactMap { $0?.points }.reduce(0, +)
            )
        }
        entries.sort { a, b in
            if a.points != b.points { return a.points > b.points }
            switch (a.fastest, b.fastest) {
            case let (x?, y?) where x != y: return x < y
            case (_?, nil): return true
            case (nil, _?): return false
            default:
                if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
                return a.id < b.id
            }
        }
        let allPoints = entries.map(\.points)
        for index in entries.indices where entries[index].points > 0 {
            let points = entries[index].points
            entries[index].rank = 1 + allPoints.filter { $0 > points }.count
        }
        self.entries = entries
    }
}
