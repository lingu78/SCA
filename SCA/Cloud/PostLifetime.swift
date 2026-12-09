import CloudKit
import Foundation

/// Bilderna lever i 24 timmar, räknat från när de togs.
///
/// När tiden gått ut döljs inlägget direkt i allas appar, eftersom varje app
/// räknar ut det själv. Själva posten med bilderna raderas ur ägarens iCloud
/// av ägarens app: när den öppnas, när tiden går ut medan den är öppen, eller
/// när iOS väcker den i bakgrunden.
enum PostLifetime {
    static let duration: TimeInterval = 24 * 3600

    static func expiry(of takenAt: Date) -> Date {
        takenAt.addingTimeInterval(duration)
    }

    static func isExpired(_ takenAt: Date, now: Date = .now) -> Bool {
        now >= expiry(of: takenAt)
    }

    /// Kort text för tiden som är kvar: "23 h", "45 min".
    static func remainingText(until expiry: Date, now: Date = .now) -> String {
        let seconds = expiry.timeIntervalSince(now)
        if seconds >= 3600 { return String(localized: "\(Int(seconds / 3600)) h") }
        return String(localized: "\(max(1, Int((seconds / 60).rounded(.up)))) min")
    }
}

/// Vad som ska raderas ur den egna zonen när tiden gått ut.
///
/// Ren logik utan CloudKit-anrop. Gillningar ligger i den som gillar egna
/// zon, så varje app städar bara sina egna: en gillning raderas när inlägget
/// den gäller har gått ut eller raderats.
struct ExpiryCleanup {
    struct OwnPost {
        let id: CKRecord.ID
        let takenAt: Date
    }

    struct OwnLike {
        let id: CKRecord.ID
        let postID: String
        let createdAt: Date
    }

    var postIDs: [CKRecord.ID] = []
    var likeIDs: [CKRecord.ID] = []
    /// När nästa egna inlägg eller gillning går ut. Styr bakgrundsrensningen.
    var nextExpiry: Date?

    var isEmpty: Bool { postIDs.isEmpty && likeIDs.isEmpty }

    /// - Parameters:
    ///   - knownPosts: tagningstiden för alla inlägg som hämtades, även
    ///     utgångna, med recordName som nyckel.
    ///   - knownPostsComplete: true om alla zoner gick att hämta. Då betyder
    ///     ett inlägg som saknas att ägaren har raderat det.
    static func plan(
        ownPosts: [OwnPost],
        ownLikes: [OwnLike],
        knownPosts: [String: Date],
        knownPostsComplete: Bool,
        now: Date = .now
    ) -> ExpiryCleanup {
        var plan = ExpiryCleanup()
        func consider(_ date: Date) {
            if plan.nextExpiry.map({ date < $0 }) ?? true { plan.nextExpiry = date }
        }

        for post in ownPosts {
            if PostLifetime.isExpired(post.takenAt, now: now) {
                plan.postIDs.append(post.id)
            } else {
                consider(PostLifetime.expiry(of: post.takenAt))
            }
        }

        for like in ownLikes {
            let takenAt = knownPosts[like.postID]
            let expired: Bool
            if PostLifetime.isExpired(like.createdAt, now: now) {
                // Man gillar medan inlägget syns, så inlägget har gått ut senast nu.
                expired = true
            } else if let takenAt {
                expired = PostLifetime.isExpired(takenAt, now: now)
            } else {
                expired = knownPostsComplete
            }
            if expired {
                plan.likeIDs.append(like.id)
            } else {
                consider(PostLifetime.expiry(of: takenAt ?? like.createdAt))
            }
        }
        return plan
    }
}
