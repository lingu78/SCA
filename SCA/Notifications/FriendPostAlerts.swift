import Foundation

/// Vilka nya bilder från vänner som ska ge en notis.
///
/// Ren logik utan CloudKit och notiser, så att den kan kontrolleras på en Mac
/// (`scripts/test-scoring.sh`). Hämtningen och själva notiserna sköts av
/// `FriendPostNotifier`.
enum FriendPostAlerts {
    /// Ett inlägg som hämtats från en väns zon.
    struct Post: Equatable {
        /// Postens recordName, ett UUID.
        let id: String
        /// Vännen, alltså ägaren av zonen i iCloud. Samma som `FeedPost.authorID`.
        let friend: String
        /// Namnet vännen skrivit i appen, om det gick att läsa.
        let name: String?
        let takenAt: Date
        /// När iCloud tog emot inlägget (`creationDate`).
        let uploadedAt: Date?
    }

    /// Så länge ett inlägg kommer ihåg som sett. Längre än inläggens livstid,
    /// så att ett inlägg aldrig glöms medan det fortfarande syns.
    static let seenMemory: TimeInterval = 2 * PostLifetime.duration

    /// Inläggen som ska ge en notis: inte sedda i flödet eller i en tidigare
    /// notis, inte utgångna, och uppladdade efter `armedAt`, när notiserna
    /// slogs på i den här telefonen. Annars skulle den första hämtningen ge
    /// en notis för varje bild som redan fanns.
    ///
    /// Bara det senaste inlägget per vän, så att en vän som delat flera
    /// bilder sedan förra hämtningen ger en notis, inte flera. Äldst först.
    static func alerts(for posts: [Post], seen: Set<String>, armedAt: Date, now: Date) -> [Post] {
        var newest: [String: Post] = [:]
        for post in posts {
            guard
                !seen.contains(post.id),
                !PostLifetime.isExpired(post.takenAt, now: now),
                (post.uploadedAt ?? post.takenAt) >= armedAt
            else { continue }
            if let current = newest[post.friend], current.takenAt >= post.takenAt { continue }
            newest[post.friend] = post
        }
        return newest.values.sorted { $0.takenAt < $1.takenAt }
    }

    /// Om vännens bild är låst för dig, med samma regel som flödet: en väns
    /// bild från idag syns först när du själv har delat en bild idag.
    static func isLocked(takenAt: Date, lastOwnPost: Date?, now: Date, calendar: Calendar = .current) -> Bool {
        guard calendar.isDate(takenAt, inSameDayAs: now) else { return false }
        guard let lastOwnPost else { return true }
        return !calendar.isDate(lastOwnPost, inSameDayAs: now)
    }

    /// Namnet i notisen: det som står i inlägget, annars det senast kända för
    /// vännen. Nil om inget finns, då säger notisen "En vän".
    static func displayName(of post: Post, known: [String: String]) -> String? {
        usableName(post.name) ?? usableName(known[post.friend])
    }

    /// Ett namn som går att visa. "Okänd" är vad appen sparar i inlägget när
    /// någon inte har skrivit något namn (`CloudStore.storedUnknownName`),
    /// samma på alla språk.
    static func usableName(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty, trimmed != "Okänd"
        else { return nil }
        return trimmed
    }

    /// Glömmer inlägg som är så gamla att de ändå inte kan ge någon notis.
    static func pruned(_ seen: [String: Date], now: Date) -> [String: Date] {
        seen.filter { now.timeIntervalSince($0.value) < seenMemory }
    }
}

/// Texterna i notisen när en vän delar en bild.
///
/// Samlade här så att de är lätta att översätta. Varje text är en
/// `String(localized:)` på engelska med en kommentar till översättaren.
/// Svenska och norska finns i `Localizable.xcstrings`. Hela meningar, inte
/// ihopsatta bitar, så att varje språk kan formulera dem på sitt sätt.
enum FriendPostText {
    static func title(name: String?) -> String {
        guard let name else {
            return String(
                localized: "A friend shared a photo",
                comment: "Title of the notification when a friend has shared a new photo and the friend's name couldn't be read."
            )
        }
        return String(
            localized: "\(name) shared a photo",
            comment: "Title of the notification when a friend has shared a new photo. The argument is the name the friend wrote in the app, e.g. Maja."
        )
    }

    static func body(locked: Bool) -> String {
        if locked {
            return String(
                localized: "Take your own photo to see it.",
                comment: "Notification text when a friend has shared a photo and you haven't shared one today. Friends' photos from today are blurred until you share your own."
            )
        }
        return String(
            localized: "Tap to see it.",
            comment: "Notification text when a friend has shared a photo that you can already see, because you have shared your own today."
        )
    }
}
