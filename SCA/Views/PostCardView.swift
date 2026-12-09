import SwiftUI

/// Ett inlägg i flödet, i samma ordning som man är van vid: vem och när,
/// bilden kant till kant, sedan gilla-raden och texten.
struct PostCardView: View {
    @EnvironmentObject private var store: CloudStore
    let post: FeedPost
    /// Hur långt efter signalen bilden togs (nil = före dagens första signal).
    var lateness: TimeInterval?
    /// Vännens bild är suddig tills du själv delat idag.
    var isLocked = false
    /// Kant till kant (smal skärm) eller rundat kort (bred skärm).
    var fullBleed = true
    var onUnlock: () -> Void = {}

    @State private var swapped = false
    @State private var burst = false

    private var isEncryptionOK: Bool {
        if case .ok = post.encryption { return true } else { return false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
                .padding(.horizontal, 16)

            image

            if !isLocked {
                actions
                    .padding(.horizontal, 16)
                details
                    .padding(.horizontal, 16)
            }
        }
    }

    // MARK: - Delar

    private var header: some View {
        HStack(spacing: 10) {
            Avatar(name: post.authorName, size: 34, ring: !post.isMine)
            VStack(alignment: .leading, spacing: 1) {
                Text(post.isMine ? "Du" : post.authorName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text(timeText)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            if let lateness, !isLocked {
                if lateness <= PhotoSignalSchedule.onTimeSeconds {
                    GlassChip(text: "I tid", systemImage: "bolt.fill", tint: Theme.accent.opacity(0.35))
                } else {
                    GlassChip(text: "Sen · \(lateText(lateness))", systemImage: "clock")
                }
            }
            Image(systemName: isEncryptionOK ? "lock.fill" : "exclamationmark.triangle.fill")
                .font(.caption.bold())
                .foregroundStyle(isEncryptionOK ? Theme.secondaryText : Theme.coral)
                .accessibilityLabel(isEncryptionOK ? "Krypterad" : "Krypteringen misslyckades")
        }
    }

    private var image: some View {
        DualImageView(
            main: swapped ? post.frontImage : post.backImage,
            inset: swapped ? post.backImage : post.frontImage,
            cornerRadius: fullBleed ? 0 : 28
        )
        .blur(radius: isLocked ? 28 : 0)
        .clipShape(RoundedRectangle(cornerRadius: fullBleed ? 0 : 28, style: .continuous))
        .overlay {
            if isLocked {
                lockedOverlay
            } else if burst {
                Image(systemName: "heart.fill")
                    .font(.system(size: 110))
                    .foregroundStyle(Theme.gradient)
                    .shadow(color: .black.opacity(0.35), radius: 20)
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            guard !isLocked else { return }
            likeWithBurst()
        }
        .onTapGesture {
            guard !isLocked else { return }
            withAnimation(.spring(duration: 0.35, bounce: 0.25)) { swapped.toggle() }
        }
        .accessibilityAction(named: "Gilla") { likeWithBurst() }
        .accessibilityAction(named: "Byt kamera") { swapped.toggle() }
    }

    private var actions: some View {
        HStack(spacing: 14) {
            Button {
                Task { await store.toggleLike(post) }
            } label: {
                Image(systemName: post.likedByMe ? "heart.fill" : "heart")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(post.likedByMe ? AnyShapeStyle(Theme.gradient) : AnyShapeStyle(Color.white))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: post.likedByMe)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.likedByMe ? "Ta bort gillning" : "Gilla")
            .sensoryFeedback(.impact(weight: .light), trigger: post.likedByMe)

            Button {
                withAnimation(.spring(duration: 0.35, bounce: 0.25)) { swapped.toggle() }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Byt vilken kamera som visas stort")
            Spacer()
        }
    }

    @ViewBuilder
    private var details: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let likesText {
                Text(likesText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            if let caption = post.caption {
                (Text(post.isMine ? "Du " : "\(post.authorName) ").bold() + Text(caption))
                    .font(.subheadline)
                    .foregroundStyle(.white)
            }
            if case .failed(let reason) = post.encryption {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.coral)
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

    // MARK: - Hjälp

    private func likeWithBurst() {
        if !post.likedByMe { Task { await store.toggleLike(post) } }
        withAnimation(.spring(duration: 0.3, bounce: 0.5)) { burst = true }
        Task {
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(.easeOut(duration: 0.25)) { burst = false }
        }
    }

    /// "Gillas av Maja", "Gillas av Maja och Elias", "Gillas av Maja och 3 till".
    private var likesText: String? {
        let names = post.likes.map { $0.isMine ? "dig" : $0.name }
        switch names.count {
        case 0: return nil
        case 1: return "Gillas av \(names[0])"
        case 2: return "Gillas av \(names[0]) och \(names[1])"
        default: return "Gillas av \(names[0]) och \(names.count - 1) till"
        }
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
    var cornerRadius: CGFloat = 28

    var body: some View {
        imageOrPlaceholder(main)
            .aspectRatio(3 / 4, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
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
