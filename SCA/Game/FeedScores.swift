import Foundation

/// Poängen för bilderna i flödet och dagens topplista, räknade på den här
/// telefonen. Alla telefoner i gruppen kommer fram till samma sak.
struct FeedScores {
    /// Resultat för bilderna som ger poäng, per recordName.
    let counted: [String: ActionScore.Result]
    let today: DailyScoreboard

    /// - Parameter friends: vännerna. De som delar med dig är med i topplistan
    ///   även utan bild idag.
    init(posts: [FeedPost], signals: PhotoSignalScheduler, myName: String, friends: [FriendLink] = [], now: Date = .now) {
        let plays = posts.map(\.play)
        counted = ActionScore.countedResults(of: plays, actionsOn: signals.actions(on:))
        today = DailyScoreboard(
            plays: plays,
            counted: counted,
            todaysActions: signals.actions(on: now),
            me: (FeedPost.myAuthorID, myName.isEmpty ? String(localized: "You") : myName),
            friends: friends.filter(\.sharesWithMe).map { (id: $0.id, name: $0.name) },
            now: now
        )
    }

    /// Nil om bilden inte ger poäng: tagen före dagens första Action!, eller
    /// en extra bild efter en Action! som du redan svarat på.
    func result(for post: FeedPost) -> ActionScore.Result? {
        counted[post.id.recordName]
    }

    /// Ditt resultat för senaste Action! som gått.
    var myLatest: ActionScore.Result? {
        today.me?.results.last ?? nil
    }

    /// Vad en ny bild ger om den laddas upp nu. Nil före dagens första
    /// Action!. `counts` är false om du redan har en bild till samma Action!.
    static func preview(
        takenAt: Date,
        posts: [FeedPost],
        signals: PhotoSignalScheduler,
        now: Date = .now
    ) -> (result: ActionScore.Result, counts: Bool)? {
        let time = ActionScore.scoredTime(takenAt: takenAt, uploadedAt: now)
        guard let result = ActionScore.result(at: time, actions: signals.actions(on: time)) else { return nil }
        let alreadyAnswered = posts.contains { $0.isMine && $0.play.scoredTime >= result.action }
        return (result, !alreadyAnswered)
    }
}
