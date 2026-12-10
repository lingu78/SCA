import SwiftUI

/// Dagens topplista i helhet: placeringar, varje Action! för sig och hur
/// poängen räknas.
struct ScoreboardView: View {
    @EnvironmentObject private var store: CloudStore
    @EnvironmentObject private var signals: PhotoSignalScheduler
    @Environment(\.dismiss) private var dismiss
    @AppStorage("displayName") private var displayName = ""
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Räknas om varje minut, så att en ny Action! syns även om listan är öppen.
        TimelineView(.everyMinute) { context in
            let board = FeedScores(posts: store.posts, signals: signals, myName: displayName, friends: store.friends, now: context.date).today
            let waiting = store.friends.filter(\.isWaiting)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    standings(board)
                    if !waiting.isEmpty {
                        waitingSection(waiting)
                    }
                    if !board.actions.isEmpty {
                        actions(board)
                    }
                    rules
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 32)
                .frame(maxWidth: 600)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .scaSoftScrollEdges()
            .safeAreaInset(edge: .top) { topBar }
        }
        .background { AmbientBackground(intensity: 0.7) }
        .preferredColorScheme(.dark)
        .presentationDragIndicator(.visible)
    }

    private var topBar: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Today's leaderboard")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalizedFirst)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            IconButton(systemName: "xmark", label: "Close") { dismiss() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .frame(maxWidth: 600)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Placeringar

    private func standings(_ board: DailyScoreboard) -> some View {
        VStack(spacing: 0) {
            ForEach(board.entries) { entry in
                if entry.id != board.entries.first?.id {
                    Rectangle()
                        .fill(Color.white.opacity(0.08))
                        .frame(height: 0.5)
                        .padding(.leading, 104)
                }
                row(entry, board: board)
            }
        }
        .padding(.vertical, 6)
        .scaGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }

    private func row(_ entry: DailyScoreboard.Entry, board: DailyScoreboard) -> some View {
        HStack(spacing: 12) {
            Group {
                if entry.rank == 1 {
                    Image(systemName: "crown.fill")
                        .foregroundStyle(Theme.gradient)
                } else if let rank = entry.rank {
                    Text(verbatim: "\(rank)")
                } else {
                    Text(verbatim: "–")
                }
            }
            .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
            .foregroundStyle(Theme.secondaryText)
            .frame(width: 24)

            Avatar(name: entry.name, size: 40, ring: entry.rank == 1)
                .opacity(entry.points > 0 ? 1 : 0.55)
                .frame(width: 46, height: 46) // samma bredd med och utan ring

            if typeSize.isAccessibilitySize {
                // De största textstorlekarna: poängen under namnet, så att
                // undertexten får hela bredden i stället för en smal spalt.
                VStack(alignment: .leading, spacing: 2) {
                    nameText(entry)
                    pointsText(entry)
                    summaryText(entry, board: board)
                }
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    nameText(entry)
                    summaryText(entry, board: board)
                }
                .layoutPriority(1)
                Spacer(minLength: 8)
                pointsText(entry)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText(entry, board: board))
    }

    private func nameText(_ entry: DailyScoreboard.Entry) -> some View {
        Text(entry.displayName)
            .font(.headline)
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    /// Med stor text hamnar "snabbast 0:41" på en egen rad i stället för att klippas.
    private func summaryText(_ entry: DailyScoreboard.Entry, board: DailyScoreboard) -> some View {
        SplitLine(parts: summary(entry, board: board))
            .font(.caption)
            .foregroundStyle(Theme.secondaryText)
    }

    /// Följer textstorleken (20 punkter i standardstorlek) och klipps aldrig.
    private func pointsText(_ entry: DailyScoreboard.Entry) -> some View {
        Text("\(entry.points) pts")
            .font(.system(.title3, design: .rounded, weight: .heavy).monospacedDigit())
            .foregroundStyle(entry.points > 0 ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.tertiaryText))
            .fixedSize()
    }

    /// "2 av 3 Action! · snabbast 0:41", eller varför poängen saknas.
    private func summary(_ entry: DailyScoreboard.Entry, board: DailyScoreboard) -> [String] {
        guard let fastest = entry.fastest else {
            return [board.actions.isEmpty ? String(localized: "Waiting for the first Action!") : String(localized: "No points yet")]
        }
        return [
            String(localized: "\(entry.answered) of \(board.actions.count) answered"),
            String(localized: "fastest \(ActionScore.delayText(fastest))"),
        ]
    }

    private func accessibilityText(_ entry: DailyScoreboard.Entry, board: DailyScoreboard) -> String {
        var text = String(localized: "\(entry.displayName), \(entry.points) points")
        if let fastest = entry.fastest {
            text += ", " + String(localized: "\(entry.answered) of \(board.actions.count) answered, fastest \(ActionScore.spokenDelay(fastest))")
        }
        return entry.rank.map { String(localized: "Place \($0), \(text)") } ?? text
    }

    // MARK: - Väntar på att dela med dig

    /// Vänner du bjudit in men som inte delar med dig än. Deras bilder och
    /// poäng går inte att se förrän de bjuder in dig tillbaka.
    private func waitingSection(_ waiting: [FriendLink]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Waiting to share with you")
                .font(.title3.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(waiting) { friend in
                    if friend.id != waiting.first?.id {
                        Rectangle()
                            .fill(Color.white.opacity(0.08))
                            .frame(height: 0.5)
                            .padding(.leading, 74)
                    }
                    waitingRow(friend)
                }
                Text("Sharing goes one way. Their photos and points show up here as soon as they invite you back.")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
            }
            .padding(.vertical, 6)
            .scaGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        }
    }

    private func waitingRow(_ friend: FriendLink) -> some View {
        HStack(alignment: typeSize.isAccessibilitySize ? .top : .center, spacing: 12) {
            Avatar(name: friend.name, size: 40)
                .opacity(0.4)
                .frame(width: 46, height: 46)
            if typeSize.isAccessibilitySize {
                // De största textstorlekarna: knappen under texten, så att
                // texten får hela bredden.
                VStack(alignment: .leading, spacing: 8) {
                    waitingText(friend)
                    askButton(friend)
                }
                Spacer(minLength: 0)
            } else {
                waitingText(friend)
                    .layoutPriority(1)
                Spacer(minLength: 8)
                askButton(friend)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func waitingText(_ friend: FriendLink) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(friend.name)
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(friend.myInvite == .accepted
                 ? String(localized: "Sees your photos, hasn't shared back yet")
                 : String(localized: "Invited, hasn't accepted yet"))
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Ett färdigt meddelande att skicka till vännen, t.ex. i Meddelanden.
    /// Bara för den som tackat ja: den som inte gjort det har redan en inbjudan.
    @ViewBuilder
    private func askButton(_ friend: FriendLink) -> some View {
        if friend.myInvite == .accepted {
            ShareLink(item: String(localized: "Share your SCA photos with me too, so we see each other's photos and points. Open SCA and tap Invite on the home screen.")) {
                Label("Ask", systemImage: "paperplane.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 4)
            }
            .scaSecondaryButton()
            // Knappen behåller sin bredd, texten bredvid bryts i stället.
            .fixedSize()
            .accessibilityLabel(String(localized: "Ask \(friend.name) to share"))
        }
    }

    // MARK: - Varje Action!

    private func actions(_ board: DailyScoreboard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Each Action!")
                .font(.title3.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
            // Senaste först.
            ForEach(board.actions.indices.reversed(), id: \.self) { index in
                actionCard(index: index, board: board)
            }
        }
    }

    private func actionCard(index: Int, board: DailyScoreboard) -> some View {
        let answers = board.entries
            .compactMap { entry in entry.results[index].map { Answer(entry: entry, result: $0) } }
            .sorted { $0.result.delay < $1.result.delay }
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Action! \(board.actions[index].formatted(date: .omitted, time: .shortened))", systemImage: "bolt.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                Spacer()
                Text(answers.isEmpty ? "No photos" : "\(answers.count) photos")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
            if answers.isEmpty {
                Text("Nobody managed to take a photo.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(answers) { answer in
                HStack(spacing: 10) {
                    Avatar(name: answer.entry.name, size: 28)
                    Text(answer.entry.displayName)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(ActionScore.delayText(answer.result.delay))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                    Text("\(answer.result.points) pts")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 52, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(answer.entry.displayName), \(ActionScore.spokenDelay(answer.result.delay)), \(answer.result.points) points")
            }
        }
        .padding(16)
        .scaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private struct Answer: Identifiable {
        let entry: DailyScoreboard.Entry
        let result: ActionScore.Result
        var id: String { entry.id }
    }

    // MARK: - Regler

    private var rules: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("How points work")
                .font(.title3.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 14) {
                rule("bolt.fill", "\(ActionScore.fullPoints) points if you take the photo within a minute of Action!.")
                rule("chart.line.downtrend.xyaxis", "Then \(Int(60 / ActionScore.secondsPerPoint)) points less every minute, down to \(ActionScore.minimumPoints) points. A late photo beats no photo.")
                rule("1.circle.fill", "Only your first photo after each Action! scores points.")
                rule("checkmark.shield.fill", "A photo counts as taken no more than \(Int(ActionScore.uploadGrace / 60)) minutes before it was uploaded, and iCloud sets that time. Changing the clock won't help.")
                rule("trash.fill", "If you delete a photo, its points disappear too.")
                rule("person.2.fill", "Friends who've invited you show up here. Invite them back so they can see your photos and points too.")
                rule("moon.stars.fill", "The leaderboard starts over every day.")
            }
            .padding(16)
            .scaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    private func rule(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.gradient)
                .frame(width: 22)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Topplistan på startsidan

/// Avatar med placering och poäng, för raden på startsidan.
struct LeaderboardAvatar: View {
    let entry: DailyScoreboard.Entry

    var body: some View {
        VStack(spacing: 6) {
            Avatar(name: entry.name, size: 52, ring: entry.points > 0)
                .opacity(entry.points > 0 ? 1 : 0.55)
                .frame(width: 58, height: 58) // samma höjd med och utan ring
                .overlay(alignment: .bottomTrailing) {
                    RankBadge(rank: entry.rank)
                        .offset(x: 2, y: 2)
                }
            VStack(spacing: 1) {
                Text(entry.displayName)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("\(entry.points) pts")
                    .font(.caption.weight(.heavy).monospacedDigit())
                    .foregroundStyle(entry.points > 0 ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.tertiaryText))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint("Shows the full leaderboard")
    }

    private var accessibilityText: String {
        let text = String(localized: "\(entry.displayName), \(entry.points) points")
        return entry.rank.map { String(localized: "Place \($0), \(text)") } ?? text
    }
}

/// En vän som du bjudit in men som inte delar med dig än, för raden på startsidan.
struct WaitingAvatar: View {
    let friend: FriendLink

    var body: some View {
        VStack(spacing: 6) {
            Avatar(name: friend.name, size: 52)
                .opacity(0.35)
                .frame(width: 58, height: 58)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "hourglass")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(Color(white: 0.18)))
                        .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                        .offset(x: 2, y: 2)
                }
            VStack(spacing: 1) {
                Text(friend.name)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("Waiting")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(localized: "\(friend.name), waiting to share with you"))
        .accessibilityHint("Shows the full leaderboard")
    }
}

/// Liten bricka med placeringen. Ettan får en krona.
struct RankBadge: View {
    let rank: Int?
    var size: CGFloat = 22

    var body: some View {
        if let rank {
            ZStack {
                if rank == 1 {
                    Circle().fill(Theme.gradient)
                    Image(systemName: "crown.fill")
                        .font(.system(size: size * 0.5, weight: .bold))
                        .foregroundStyle(.black)
                } else {
                    Circle().fill(Color(white: 0.18))
                    Text(verbatim: "\(rank)")
                        .font(.system(size: size * 0.55, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Theme.background, lineWidth: 2))
        }
    }
}

extension DailyScoreboard.Entry {
    /// "Du" för dig själv, annars namnet.
    var displayName: String { isMe ? String(localized: "You") : name }
}
