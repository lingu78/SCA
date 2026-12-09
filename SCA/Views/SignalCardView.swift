import SwiftUI

/// Startsidans huvudkort: visar om signalen precis gått eller när nästa kommer,
/// och dagens signaler som punkter på en tidslinje 07–21.
struct SignalCardView: View {
    @EnvironmentObject private var signals: PhotoSignalScheduler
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
        let remaining = latest.map { PhotoSignalSchedule.onTimeSeconds - now.timeIntervalSince($0) } ?? 0
        let isLive = remaining > 0 && !hasPostedSinceLatestSignal

        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                Label(isLive ? "Signal nu" : "Dagens signaler", systemImage: isLive ? "bolt.fill" : "bell.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isLive ? Theme.accent : Theme.secondaryText)
                    .symbolEffect(.pulse, isActive: isLive)
                Spacer()
                Text("\(passedCount(now)) av \(signals.todaysSignals.count) idag")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Theme.tertiaryText)
            }

            if isLive {
                VStack(alignment: .leading, spacing: 4) {
                    Text(countdown(remaining))
                        .font(.system(size: 56, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(Theme.gradient)
                        .contentTransition(.numericText(countsDown: true))
                    Text("kvar för att vara i tid. Alla tar en bild nu.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                }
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
                         ? "\(left == 1 ? "En signal" : "\(left) signaler") kvar idag. Ingen vet när."
                         : "Nya signaler i morgon mellan 7 och 21.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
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
        .accessibilityLabel("Signaler hittills idag: \(signals.todaysSignals.filter { $0 <= now }.map { $0.formatted(date: .omitted, time: .shortened) }.joined(separator: ", "))")
    }

    private func passedCount(_ now: Date) -> Int {
        signals.todaysSignals.filter { $0 <= now }.count
    }

    private func countdown(_ seconds: TimeInterval) -> String {
        let total = max(Int(seconds.rounded(.up)), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
