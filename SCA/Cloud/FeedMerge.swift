import Foundation

/// Vad flödet ska visa efter en hämtning som delvis misslyckats.
///
/// Grundregeln: det som inte gick att hämta den här gången visas som förut,
/// i stället för att försvinna ur flödet tills nästa hämtning lyckas. Förut
/// ersattes hela flödet med det som hann hämtas, så ett enda fel från iCloud
/// tömde flödet, topplistan och vännerna.
///
/// Ren logik utan CloudKit-anrop, så att den kan kontrolleras på en Mac
/// (`scripts/test-scoring.sh`).
enum FeedMerge {
    /// Hur hämtningen gick.
    struct Outcome<ID: Hashable, Zone: Hashable> {
        /// Inlägg som hämtades nu.
        var fetched: Set<ID> = []
        /// Den egna zonen gick inte att hämta.
        var ownFailed = false
        /// Listan över vännernas zoner gick inte att hämta.
        var friendListFailed = false
        /// Vänners zoner som listades men inte gick att hämta.
        var failedZones: Set<Zone> = []
        /// Enskilda poster som inte gick att hämta.
        var failedRecords: Set<ID> = []

        /// Allt gick att hämta. Då betyder ett inlägg som saknas att ägaren
        /// har raderat det.
        var isComplete: Bool {
            !ownFailed && !friendListFailed && failedZones.isEmpty && failedRecords.isEmpty
        }
    }

    /// Om ett inlägg som visades före hämtningen ska visas kvar efter den.
    static func keeps<ID: Hashable, Zone: Hashable>(
        id: ID,
        zone: Zone,
        isMine: Bool,
        after outcome: Outcome<ID, Zone>
    ) -> Bool {
        if outcome.fetched.contains(id) { return false }
        if outcome.failedRecords.contains(id) { return true }
        if isMine { return outcome.ownFailed }
        return outcome.friendListFailed || outcome.failedZones.contains(zone)
    }
}
