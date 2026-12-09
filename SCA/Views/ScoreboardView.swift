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
            let board = FeedScores(posts: store.posts, signals: signals, myName: displayName, now: context.date).today
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    standings(board)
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
                Text("Dagens topplista")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            IconButton(systemName: "xmark", label: "Stäng") { dismiss() }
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
                    Text("\(rank)")
                } else {
                    Text("–")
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
        Text(entry.isMe ? "Du" : entry.name)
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
        Text("\(entry.points) p")
            .font(.system(.title3, design: .rounded, weight: .heavy).monospacedDigit())
            .foregroundStyle(entry.points > 0 ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.tertiaryText))
            .fixedSize()
    }

    /// "2 av 3 Action! · snabbast 0:41", eller varför poängen saknas.
    private func summary(_ entry: DailyScoreboard.Entry, board: DailyScoreboard) -> [String] {
        guard let fastest = entry.fastest else {
            return [board.actions.isEmpty ? "Väntar på första Action!" : "Inga poäng än"]
        }
        return [
            "\(entry.answered) av \(board.actions.count) Action!",
            "snabbast \(ActionScore.delayText(fastest))",
        ]
    }

    private func accessibilityText(_ entry: DailyScoreboard.Entry, board: DailyScoreboard) -> String {
        let name = entry.isMe ? "Du" : entry.name
        let place = entry.rank.map { "Plats \($0). " } ?? ""
        var text = "\(place)\(name), \(entry.points) poäng"
        if let fastest = entry.fastest {
            text += ", \(entry.answered) av \(board.actions.count) Action!, snabbast \(ActionScore.spokenDelay(fastest))"
        }
        return text
    }

    // MARK: - Varje Action!

    private func actions(_ board: DailyScoreboard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Varje Action!")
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
                Text(answers.isEmpty ? "Inga bilder" : "\(answers.count) \(answers.count == 1 ? "bild" : "bilder")")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.tertiaryText)
            }
            if answers.isEmpty {
                Text("Ingen hann ta en bild.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(answers) { answer in
                HStack(spacing: 10) {
                    Avatar(name: answer.entry.name, size: 28)
                    Text(answer.entry.isMe ? "Du" : answer.entry.name)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(ActionScore.delayText(answer.result.delay))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                    Text("\(answer.result.points) p")
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .frame(minWidth: 52, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(answer.entry.isMe ? "Du" : answer.entry.name), \(ActionScore.spokenDelay(answer.result.delay)), \(answer.result.points) poäng")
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
            Text("Så funkar poängen")
                .font(.title3.bold())
                .foregroundStyle(.white)
                .padding(.horizontal, 4)
            VStack(alignment: .leading, spacing: 14) {
                rule("bolt.fill", "\(ActionScore.fullPoints) p om du tar bilden inom en minut efter Action!.")
                rule("chart.line.downtrend.xyaxis", "Sedan \(Int(60 / ActionScore.secondsPerPoint)) p mindre i minuten, ner till \(ActionScore.minimumPoints) p. En sen bild är bättre än ingen.")
                rule("1.circle.fill", "Bara din första bild efter varje Action! ger poäng.")
                rule("checkmark.shield.fill", "Bilden räknas som tagen högst \(Int(ActionScore.uploadGrace / 60)) minuter före uppladdningen, och den tiden sätter iCloud. Att ställa om klockan hjälper inte.")
                rule("trash.fill", "Raderar du en bild försvinner poängen för den.")
                rule("person.2.fill", "Här syns vänner som bjudit in dig. Bjud in dem tillbaka, så ser de också dina bilder och poäng.")
                rule("moon.stars.fill", "Topplistan börjar om varje dag.")
            }
            .padding(16)
            .scaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    private func rule(_ icon: String, _ text: String) -> some View {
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
                Text(entry.isMe ? "Du" : entry.name)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text("\(entry.points) p")
                    .font(.caption.weight(.heavy).monospacedDigit())
                    .foregroundStyle(entry.points > 0 ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Theme.tertiaryText))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: 64)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(entry.rank.map { "Plats \($0), " } ?? "")\(entry.isMe ? "du" : entry.name), \(entry.points) poäng")
        .accessibilityHint("Visar hela topplistan")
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
                    Text("\(rank)")
                        .font(.system(size: size * 0.55, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .overlay(Circle().stroke(Theme.background, lineWidth: 2))
        }
    }
}
