import Foundation

/// En vän och åt vilket håll delningen går.
///
/// En inbjudan gäller bara åt ett håll: den du bjuder in ser dina bilder, men
/// du ser vännens bilder först när vännen bjuder in dig tillbaka. Vänner känns
/// igen på sitt iCloud-id (`recordName` för användarposten), som är samma sak
/// som ägaren av vännens zon i den delade databasen.
struct FriendLink: Identifiable, Hashable {
    /// iCloud-id, eller ett eget id för en inbjudan som inte hunnit knytas till någon.
    let id: String
    let name: String
    /// Vännen delar sina bilder med dig, så du ser bilder och poäng.
    let sharesWithMe: Bool
    /// Din inbjudan till vännen.
    let myInvite: Invite

    enum Invite: Hashable {
        /// Du har inte bjudit in vännen.
        case none
        /// Inbjuden, men har inte tackat ja.
        case pending
        /// Vännen har tackat ja och ser dina bilder.
        case accepted
    }

    /// Vännen delar med dig men du inte med vännen: föreslå att bjuda in tillbaka.
    var shouldInviteBack: Bool { sharesWithMe && myInvite == .none }

    /// Du har bjudit in vännen, men vännen delar inte med dig än.
    var isWaiting: Bool { !sharesWithMe && myInvite != .none }
}

enum FriendLinks {
    /// En deltagare i din delning (inte du själv).
    struct Participant: Hashable {
        /// Nil tills inbjudan knutits till ett iCloud-konto.
        let userID: String?
        let name: String?
        let accepted: Bool
    }

    /// En väns zon i den delade databasen, alltså en vän som delar med dig.
    struct Zone: Hashable {
        let ownerID: String
        let name: String?
    }

    /// Slår ihop vilka du delar med och vilka som delar med dig.
    /// - Parameters:
    ///   - invitedBack: vänner du nyss bjudit in tillbaka från appen. En
    ///     inbjudan via Meddelanden knyts till vännens iCloud-konto först när
    ///     vännen tackar ja, så till dess räknas den som väntande.
    ///   - fallbackName: namn när varken inlägg eller iCloud ger något.
    static func combine(
        participants: [Participant],
        zones: [Zone],
        invitedBack: Set<String> = [],
        fallbackName: String
    ) -> [FriendLink] {
        var links: [FriendLink] = []
        var seen: Set<String> = []
        // Inbjudningar som inte knutits till något konto än.
        var anonymous = participants.indices.filter { participants[$0].userID == nil && !participants[$0].accepted }
        var consumed: Set<Int> = []

        for zone in zones where !seen.contains(zone.ownerID) {
            seen.insert(zone.ownerID)
            let invites = participants.filter { $0.userID == zone.ownerID }
            var invite: FriendLink.Invite = invites.contains(where: \.accepted) ? .accepted : (invites.isEmpty ? .none : .pending)
            if invitedBack.contains(zone.ownerID) {
                if invite == .none { invite = .pending }
                // Inbjudan via Meddelanden har inget konto än. Den hör till den
                // här vännen, även om vännen också lagts till direkt i delningen.
                if invite != .accepted, !anonymous.isEmpty { consumed.insert(anonymous.removeFirst()) }
            }
            let name = usable(zone.name) ?? invites.lazy.compactMap { usable($0.name) }.first ?? fallbackName
            links.append(FriendLink(id: zone.ownerID, name: name, sharesWithMe: true, myInvite: invite))
        }

        var unnamedIndex = 0
        for (index, participant) in participants.enumerated() where !consumed.contains(index) {
            if let userID = participant.userID {
                guard !seen.contains(userID) else { continue }
                seen.insert(userID)
            }
            let id: String
            if let userID = participant.userID {
                id = userID
            } else {
                unnamedIndex += 1
                id = "invite-\(unnamedIndex)"
            }
            links.append(FriendLink(
                id: id,
                name: usable(participant.name) ?? fallbackName,
                sharesWithMe: false,
                myInvite: participant.accepted ? .accepted : .pending
            ))
        }

        // Vänner som delar med dig först, sedan de som tackat ja, sedan i bokstavsordning.
        return links.sorted { a, b in
            if a.sharesWithMe != b.sharesWithMe { return a.sharesWithMe }
            if (a.myInvite == .accepted) != (b.myInvite == .accepted) { return a.myInvite == .accepted }
            if a.name != b.name { return a.name.localizedStandardCompare(b.name) == .orderedAscending }
            return a.id < b.id
        }
    }

    private static func usable(_ name: String?) -> String? {
        guard let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}

/// Vänner du bjudit in tillbaka från appen, med datum. Sparas på telefonen.
/// Efter två veckor utan svar föreslår startsidan att bjuda in igen.
enum InvitedBack {
    private static let key = "invitedBack"
    static let lifetime: TimeInterval = 14 * 24 * 3600

    static func record(_ friendID: String, at date: Date = Date(), in defaults: UserDefaults = .standard) {
        var all = defaults.dictionary(forKey: key) as? [String: Date] ?? [:]
        all[friendID] = date
        all = all.filter { date.timeIntervalSince($0.value) < lifetime }
        defaults.set(all, forKey: key)
    }

    static func recent(now: Date = Date(), in defaults: UserDefaults = .standard) -> Set<String> {
        let all = defaults.dictionary(forKey: key) as? [String: Date] ?? [:]
        return Set(all.filter { now.timeIntervalSince($0.value) < lifetime }.keys)
    }
}

/// Att dela tillbaka utan länk i Meddelanden.
///
/// Den som delar tillbaka lägger till vännen direkt i sin delning (med vännens
/// iCloud-id, som syns som ägare av vännens zon) och lägger delningens adress
/// i en post i den publika databasen. Vännens app hittar posten, eftersom den
/// vet vem som tackat ja till dess egen inbjudan, och tackar ja automatiskt.
/// Adressen fungerar bara för den som lagts till i delningen.
enum ShareBack {
    /// Posttypen `Like` finns redan i Production, så ingen schemaändring
    /// behövs. Adressen ligger i fältet `postID`.
    static let recordType = "Like"
    static let urlField = "postID"

    /// Postens namn i den publika databasen: från vem, till vem.
    static func recordName(from sharer: String, to recipient: String) -> String {
        "shareback-\(sharer)-\(recipient)"
    }

    /// Vänner att leta efter en delning tillbaka från: de som tackat ja till
    /// din inbjudan men vars zon du inte ser.
    static func candidates(participants: [FriendLinks.Participant], zoneOwners: Set<String>) -> [String] {
        var seen: Set<String> = []
        return participants.compactMap { participant in
            guard participant.accepted, let id = participant.userID,
                  !zoneOwners.contains(id), seen.insert(id).inserted else { return nil }
            return id
        }
    }

    /// Vänner att dela tillbaka med automatiskt: de delar med dig och du har
    /// redan bjudit in dem, men de har inte tackat ja, och appen har inte
    /// redan delat tillbaka direkt.
    static func automatic(friends: [FriendLink], alreadyShared: Set<String>) -> [FriendLink] {
        friends.filter { $0.sharesWithMe && $0.myInvite == .pending && !alreadyShared.contains($0.id) }
    }
}

/// Vänner som appen delat tillbaka med direkt. Sparas på telefonen, så att
/// det inte görs om vid varje hämtning.
enum SharedBack {
    private static let key = "sharedBackDirectly"

    static func record(_ friendID: String, in defaults: UserDefaults = .standard) {
        var all = Set(defaults.stringArray(forKey: key) ?? [])
        all.insert(friendID)
        defaults.set(Array(all).sorted(), forKey: key)
    }

    static func all(in defaults: UserDefaults = .standard) -> Set<String> {
        Set(defaults.stringArray(forKey: key) ?? [])
    }
}
