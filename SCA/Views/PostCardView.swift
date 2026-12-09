import SwiftUI

/// Ett inlägg i flödet, i samma ordning som man är van vid: vem och när,
/// bilden kant till kant, sedan gilla-raden och texten.
struct PostCardView: View {
    @EnvironmentObject private var store: CloudStore
    let post: FeedPost
    /// Poängen för bilden. Nil om den togs före dagens första Action!, eller
    /// är en extra bild efter en Action! som personen redan svarat på.
    var result: ActionScore.Result?
    /// Vännens bild är suddig tills du själv delat idag.
    var isLocked = false
    /// Kant till kant (smal skärm) eller rundat kort (bred skärm).
    var fullBleed = true
    var onUnlock: () -> Void = {}

    @State private var swapped = false
    @State private var burst = false
    @State private var confirmDelete = false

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
                Text(authorLabel)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                // Med stor text hamnar "27 min sen" på en egen rad i stället för att brytas mitt i.
                SplitLine(parts: timeParts)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            if let result, !isLocked {
                GlassChip(
                    text: "\(result.points) pts",
                    systemImage: result.isOnTime ? "bolt.fill" : "clock",
                    tint: result.isOnTime ? Theme.accent.opacity(0.35) : nil
                )
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(result.points) points, \(ActionScore.spokenDelay(result.delay)) after Action!")
            }
            Image(systemName: isEncryptionOK ? "lock.fill" : "exclamationmark.triangle.fill")
                .font(.caption.bold())
                .foregroundStyle(isEncryptionOK ? Theme.secondaryText : Theme.coral)
                .accessibilityLabel(isEncryptionOK ? "Encrypted" : "Encryption failed")
            if post.isMine {
                moreMenu
            }
        }
    }

    /// Dina egna bilder kan raderas när som helst.
    private var moreMenu: some View {
        Menu {
            Button(role: .destructive) {
                confirmDelete = true
            } label: {
                Label("Delete photo", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More options")
        .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { await store.delete(post) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage)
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
        .accessibilityAction(named: "Like") { likeWithBurst() }
        .accessibilityAction(named: "Switch camera") { swapped.toggle() }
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
            .accessibilityLabel(post.likedByMe ? "Unlike" : "Like")
            .sensoryFeedback(.impact(weight: .light), trigger: post.likedByMe)

            Button {
                withAnimation(.spring(duration: 0.35, bounce: 0.25)) { swapped.toggle() }
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath.camera")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Switch which camera is shown large")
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
                (Text(verbatim: authorLabel + " ").bold() + Text(verbatim: caption))
                    .font(.subheadline)
                    .foregroundStyle(.white)
            }
            if case .failed(let reason) = post.encryption {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.coral)
            }
            TimelineView(.everyMinute) { context in
                Label("Disappears in \(PostLifetime.remainingText(until: post.expiresAt, now: context.date))", systemImage: "hourglass")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.top, 2)
        }
    }

    private var lockedOverlay: some View {
        VStack(spacing: 12) {
            Avatar(name: post.authorName, size: 48, ring: true)
            Text("\(post.authorName) has shared")
                .font(.headline)
                .foregroundStyle(.white)
            Text("Share your own photo to see it.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.8))
            Button(action: onUnlock) {
                Label("Take your photo", systemImage: "camera.fill")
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

    /// "Du" för dina egna bilder, annars vännens namn.
    private var authorLabel: String {
        post.isMine ? String(localized: "You") : post.authorName
    }

    /// Är det här din enda bild idag låses vännernas bilder igen, eftersom
    /// man måste ha delat för att se dem.
    private var deleteMessage: String {
        let calendar = Calendar.current
        var text = String(localized: "It will disappear for all your friends and can't be recovered.")
        let relocks = calendar.isDateInToday(post.takenAt)
            && !store.posts.contains { $0.isMine && $0.id != post.id && calendar.isDateInToday($0.takenAt) }
            && store.posts.contains { !$0.isMine && calendar.isDateInToday($0.takenAt) }
        if relocks {
            text += " " + String(localized: "Your friends' photos from today will be locked until you share a new one.")
        }
        return text
    }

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
        let names = post.likes.map { $0.isMine ? String(localized: "you", comment: "Object form, as in: Liked by you") : $0.name }
        switch names.count {
        case 0: return nil
        case 1: return String(localized: "Liked by \(names[0])")
        case 2: return String(localized: "Liked by \(names[0]) and \(names[1])")
        default: return String(localized: "Liked by \(names[0]) and \(names.count - 1) others")
        }
    }

    /// "Idag 12:28", och för sena bilder "Idag 12:28 · 27 min sen".
    private var timeParts: [String] {
        let calendar = Calendar.current
        let time = post.takenAt.formatted(date: .omitted, time: .shortened)
        let when: String
        if calendar.isDateInToday(post.takenAt) {
            when = String(localized: "Today \(time)")
        } else if calendar.isDateInYesterday(post.takenAt) {
            when = String(localized: "Yesterday \(time)")
        } else {
            when = post.takenAt.formatted(.dateTime.day().month().hour().minute())
        }
        guard let result, !result.isOnTime, !isLocked else { return [when] }
        return [when, String(localized: "\(lateText(result.delay)) late")]
    }

    private func lateText(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds / 60)
        if minutes < 60 { return String(localized: "\(minutes) min") }
        return String(localized: "\(minutes / 60) h \(minutes % 60) min")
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
