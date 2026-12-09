import SwiftUI

/// Startsidans huvudkort. När det är Action! (appens namn på bildsignalen)
/// visar det poängen du får just nu, som sjunker medan du väntar. Annars hur
/// det gick senast. Under det dagens Action! som punkter på en tidslinje 07–21.
struct SignalCardView: View {
    @EnvironmentObject private var signals: PhotoSignalScheduler
    @EnvironmentObject private var store: CloudStore
    @AppStorage("displayName") private var displayName = ""
    let hasPostedSinceLatestSignal: Bool
    let onCapture: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(now: context.date)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let latest = signals.latestSignal(before: now)
        let elapsed = latest.map { now.timeIntervalSince($0) } ?? .infinity
        // Live så länge poängen sjunker. Sedan ger en bild golvet, 10 p.
        let isLive = elapsed < ActionScore.decayEnd && !hasPostedSinceLatestSignal

        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Label(isLive ? "Action!" : "Dagens Action!", systemImage: isLive ? "bolt.fill" : "bell.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isLive ? Theme.accent : Theme.secondaryText)
                    .symbolEffect(.pulse, isActive: isLive)
                Spacer()
                Text("\(passedCount(now)) av \(signals.todaysSignals.count) idag")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.tertiaryText)
            }

            if isLive {
                livePoints(elapsed: elapsed)
                Button(action: onCapture) {
                    Label("Ta bilden", systemImage: "camera.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .scaPrimaryButton()
            } else {
                let left = signals.todaysSignals.filter { $0 > now }.count
                VStack(alignment: .leading, spacing: 4) {
                    Text(left > 0 ? "Håll telefonen nära" : "Klart för idag")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(left > 0
                         ? "\(left == 1 ? "En" : "\(left)") Action! kvar idag. Ingen vet när."
                         : "Nya Action! i morgon mellan 7 och 21.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
                if let latest {
                    latestResult(latest, now: now)
                }
            }

            timeline(now: now)
        }
        .padding(20)
        .scaGlass(
            in: RoundedRectangle(cornerRadius: 32, style: .continuous),
            tint: isLive ? Theme.coral.opacity(0.25) : nil
        )
        .animation(.spring(duration: 0.4), value: isLive)
    }

    /// Poängen du får om du tar bilden nu. Tickar ner en poäng var sjätte sekund.
    private func livePoints(elapsed: TimeInterval) -> some View {
        let points = ActionScore.points(delay: elapsed)
        let fullLeft = ActionScore.fullPointsWindow - elapsed
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(points)")
                    .font(.system(size: 64, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
                    .animation(.snappy, value: points)
                Text("p")
                    .font(.system(size: 34, weight: .heavy, design: .rounded))
            }
            .foregroundStyle(Theme.gradient)
            Text(fullLeft > 0
                 ? "Full pott i \(countdown(fullLeft)) till. Alla tar en bild nu."
                 : "Sjunker \(Int(60 / ActionScore.secondsPerPoint)) p i minuten. Alla tar en bild nu.")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Action! Ta bilden nu för \(points) poäng.")
    }

    /// Hur det gick på senaste Action!, eller att en bild fortfarande ger golvet.
    @ViewBuilder
    private func latestResult(_ latest: Date, now: Date) -> some View {
        let scores = FeedScores(posts: store.posts, signals: signals, myName: displayName, now: now)
        if let mine = scores.myLatest {
            Label("Senaste Action! gav dig \(mine.points) p", systemImage: mine.isOnTime ? "bolt.fill" : "clock")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.accent)
        } else {
            Label(
                "Missade du Action! \(latest.formatted(date: .omitted, time: .shortened))? En bild nu ger \(ActionScore.minimumPoints) p.",
                systemImage: "clock"
            )
            .font(.subheadline)
            .foregroundStyle(Theme.secondaryText)
        }
    }

    /// Dagens fönster 07–21 som en linje, med en punkt per signal.
    private func timeline(now: Date) -> some View {
        let calendar = Calendar.current
        let start = calendar.date(bySettingHour: 7, minute: 0, second: 0, of: now) ?? now
        let span: TimeInterval = 14 * 3600
        func position(_ date: Date) -> CGFloat {
            CGFloat(min(max(date.timeIntervalSince(start) / span, 0), 1))
        }

        return VStack(spacing: 6) {
            GeometryReader { proxy in
                let width = proxy.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12)).frame(height: 4)
                    Capsule().fill(Theme.gradient).frame(width: width * position(now), height: 4)
                    // Bara passerade signaler syns, så att nästa förblir en överraskning.
                    ForEach(signals.todaysSignals.filter { $0 <= now }, id: \.self) { signal in
                        Circle()
                            .fill(Theme.gradient)
                            .frame(width: 12, height: 12)
                            .overlay(Circle().stroke(Theme.background, lineWidth: 2))
                            .offset(x: width * position(signal) - 6)
                    }
                }
                .frame(height: 12)
            }
            .frame(height: 12)
            HStack {
                Text("07")
                Spacer()
                Text("14")
                Spacer()
                Text("21")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Theme.tertiaryText)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Action! hittills idag: \(signals.todaysSignals.filter { $0 <= now }.map { $0.formatted(date: .omitted, time: .shortened) }.joined(separator: ", "))")
    }

    private func passedCount(_ now: Date) -> Int {
        signals.todaysSignals.filter { $0 <= now }.count
    }

    private func countdown(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded(.up)), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
