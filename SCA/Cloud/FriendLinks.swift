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
            if invite == .none && invitedBack.contains(zone.ownerID) {
                invite = .pending
                if !anonymous.isEmpty { consumed.insert(anonymous.removeFirst()) }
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
