import SwiftUI

struct PostCardView: View {
    let post: FeedPost
    /// Hur långt efter signalen bilden togs (nil = före dagens första signal).
    var lateness: TimeInterval?
    /// Vännens bild är suddig tills du själv delat idag.
    var isLocked = false
    var onUnlock: () -> Void = {}
    @State private var swapped = false

    private var isEncryptionOK: Bool {
        if case .ok = post.encryption { return true } else { return false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            DualImageView(
                main: swapped ? post.frontImage : post.backImage,
                inset: swapped ? post.backImage : post.frontImage
            )
            .blur(radius: isLocked ? 28 : 0)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(alignment: .bottomLeading) {
                if !isLocked { authorPill.padding(12) }
            }
            .overlay(alignment: .topTrailing) {
                if !isLocked { badges.padding(12) }
            }
            .overlay {
                if isLocked { lockedOverlay }
            }
            .onTapGesture {
                guard !isLocked else { return }
                withAnimation(.spring(duration: 0.35, bounce: 0.25)) { swapped.toggle() }
            }

            if let caption = post.caption, !isLocked {
                Text(caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
            }

            if case .failed(let reason) = post.encryption {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.coral)
                    .padding(.horizontal, 6)
            }
        }
    }

    private var authorPill: some View {
        HStack(spacing: 10) {
            Avatar(name: post.authorName, size: 30)
            VStack(alignment: .leading, spacing: 0) {
                Text(post.isMine ? "Du" : post.authorName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(timeText)
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 14)
        .padding(.vertical, 6)
        .scaGlass(in: Capsule())
    }

    private var badges: some View {
        GlassGroup(spacing: 6) {
            HStack(spacing: 6) {
                if let lateness {
                    if lateness <= PhotoSignalSchedule.onTimeSeconds {
                        GlassChip(text: "I tid", systemImage: "bolt.fill", tint: Theme.accent.opacity(0.35))
                    } else {
                        GlassChip(text: "Sen · \(lateText(lateness))", systemImage: "clock")
                    }
                }
                Image(systemName: isEncryptionOK ? "lock.fill" : "exclamationmark.triangle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(isEncryptionOK ? .white : Theme.coral)
                    .frame(width: 30, height: 30)
                    .scaGlass(in: Circle())
                    .accessibilityLabel(isEncryptionOK ? "Krypterad" : "Krypteringen misslyckades")
            }
        }
    }

    private var lockedOverlay: some View {
        VStack(spacing: 12) {
            Avatar(name: post.authorName, size: 48, ring: true)
            Text("\(post.authorName) har delat")
                .font(.headline)
                .foregroundStyle(.white)
            Text("Dela din egen bild för att se den.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
            Button(action: onUnlock) {
                Label("Ta din bild", systemImage: "camera.fill")
                    .font(.subheadline.weight(.semibold))
            }
            .scaPrimaryButton()
            .padding(.top, 4)
        }
        .padding(24)
        .scaGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding(24)
    }

    private func lateText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return "\(minutes) min" }
        return "\(minutes / 60) h \(minutes % 60) min"
    }

    private var timeText: String {
        let calendar = Calendar.current
        let time = post.takenAt.formatted(date: .omitted, time: .shortened)
        if calendar.isDateInToday(post.takenAt) { return "Idag \(time)" }
        if calendar.isDateInYesterday(post.takenAt) { return "Igår \(time)" }
        return post.takenAt.formatted(.dateTime.day().month().hour().minute())
    }
}

/// Stor bild med den andra kamerans bild som en liten ruta i hörnet.
struct DualImageView: View {
    let main: UIImage?
    let inset: UIImage?

    var body: some View {
        imageOrPlaceholder(main)
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(alignment: .topLeading) {
                GeometryReader { proxy in
                    let width = proxy.size.width * 0.3
                    imageOrPlaceholder(inset)
                        .frame(width: width, height: width * 4 / 3)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(.white.opacity(0.85), lineWidth: 2)
                        )
                        .shadow(color: .black.opacity(0.4), radius: 8, y: 4)
                        .padding(14)
                }
            }
    }

    @ViewBuilder
    private func imageOrPlaceholder(_ image: UIImage?) -> some View {
        if let image {
            Color.clear.overlay(
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            )
            .clipped()
        } else {
            Rectangle()
                .fill(Theme.card)
                .overlay(Image(systemName: "lock.slash").foregroundStyle(Theme.secondaryText))
        }
    }
}
