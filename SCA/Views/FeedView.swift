import SwiftUI

/// Startsidan: Action!-kortet överst, dagens topplista, och flödet indelat i dagar.
struct FeedView: View {
    @EnvironmentObject private var store: CloudStore
    @EnvironmentObject private var signals: PhotoSignalScheduler
    @AppStorage("displayName") private var displayName = ""
    /// Förslag att bjuda in tillbaka som stängts. Visas igen nästa gång appen startar.
    @State private var dismissedInviteBack: Set<String> = []
    @State private var showCamera = false
    @State private var showDiagnostics = false
    @State private var showScoreboard = false

    private var calendar: Calendar { .current }

    private var hasPostedToday: Bool {
        store.posts.contains { $0.isMine && calendar.isDateInToday($0.takenAt) }
    }

    private var hasPostedSinceLatestSignal: Bool {
        guard let latest = signals.latestSignal() else { return false }
        return store.posts.contains { $0.isMine && $0.takenAt >= latest }
    }

    /// Det är Action! och du har inte delat: kortet visar då sin egen knapp.
    private func isSignalLive(at now: Date) -> Bool {
        guard let latest = signals.latestSignal(before: now) else { return false }
        return now.timeIntervalSince(latest) < ActionScore.decayEnd && !hasPostedSinceLatestSignal
    }

    /// Låsta vänbilder har en egen knapp, så den flytande döljs då.
    private var hasLockedPosts: Bool {
        !hasPostedToday && todaysPosts.contains { !$0.isMine }
    }

    /// En vän som delar med dig men som du inte bjudit in.
    private var inviteBackFriend: FriendLink? {
        store.friends.first { $0.shouldInviteBack && !dismissedInviteBack.contains($0.id) }
    }

    private var todaysPosts: [FeedPost] { store.posts.filter { calendar.isDateInToday($0.takenAt) } }
    private var earlierPosts: [FeedPost] { store.posts.filter { !calendar.isDateInToday($0.takenAt) } }

    var body: some View {
        GeometryReader { geo in
            let columns = geo.size.width >= 700 ? 2 : 1
            let scores = FeedScores(posts: store.posts, signals: signals, myName: displayName, friends: store.friends)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 24) {
                        header
                        if let friend = inviteBackFriend {
                            InviteBackCard(
                                name: friend.name,
                                onInvite: { Task { await store.presentInviteSheet(for: friend) } },
                                onDismiss: {
                                    _ = withAnimation(.spring(duration: 0.35)) { dismissedInviteBack.insert(friend.id) }
                                }
                            )
                            .transition(.opacity)
                        }
                        SignalCardView(hasPostedSinceLatestSignal: hasPostedSinceLatestSignal) { showCamera = true }
                        if signals.authorization == .denied {
                            notificationsOff
                        }
                        leaderboard(scores.today, waiting: store.friends.filter(\.isWaiting))
                    }
                    .padding(.horizontal, 16)
                    .frame(maxWidth: columns == 1 ? 600 : 1100)
                    .frame(maxWidth: .infinity)

                    if store.posts.isEmpty && !store.isRefreshing {
                        emptyState
                            .padding(.horizontal, 16)
                            .frame(maxWidth: 600)
                            .frame(maxWidth: .infinity)
                    } else {
                        section("Today", posts: todaysPosts, scores: scores, columns: columns, width: geo.size.width)
                        section("Earlier", posts: earlierPosts, scores: scores, columns: columns, width: geo.size.width)
                    }
                }
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .scaSoftScrollEdges()
            .refreshable { await store.refreshFeed() }
            .overlay {
                if store.isRefreshing && store.posts.isEmpty {
                    ProgressView().tint(.white)
                }
            }
            .scaBottomBar {
                TimelineView(.periodic(from: .now, by: 5)) { context in
                    if !isSignalLive(at: context.date) && !hasLockedPosts { captureButton }
                }
            }
        }
        // Körs varje gång flödet visas, även när kameran stängs. Har flödet
        // hämtats nyss, t.ex. efter en uppladdning, hämtas det inte igen.
        .task { await store.refreshFeedIfReady() }
        .task { openDemoScreen() }
        // Ta bort nästa inlägg ur flödet precis när det blir 24 timmar gammalt.
        .task(id: store.nextExpiry) {
            guard let next = store.nextExpiry else { return }
            let wait = next.timeIntervalSinceNow + 1
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            store.pruneExpired()
        }
        .onChange(of: signals.openCameraRequested, initial: true) { _, requested in
            guard requested else { return }
            signals.openCameraRequested = false
            showCamera = true
        }
        .fullScreenCover(isPresented: $showCamera) {
            CameraView()
        }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsView()
        }
        .sheet(isPresented: $showScoreboard) {
            ScoreboardView()
        }
        // Direkt efter att du tackat ja till en inbjudan: dela tillbaka?
        .alert(
            Text("Share back with \(store.shareBackPrompt?.name ?? "")?"),
            isPresented: Binding(
                get: { store.shareBackPrompt != nil },
                set: { if !$0 { store.shareBackPrompt = nil } }
            ),
            presenting: store.shareBackPrompt
        ) { friend in
            Button("Share with \(friend.name)") {
                Task {
                    // Låt frågan stängas innan Apples inbjudningsvy visas.
                    try? await Task.sleep(for: .milliseconds(600))
                    await store.presentInviteSheet(for: friend)
                }
            }
            Button("Not now", role: .cancel) {}
        } message: { friend in
            Text("\(friend.name) can't see your photos or points until you share back.")
        }
    }

    // MARK: - Delar

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Wordmark(size: 30)
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalizedFirst)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    IconButton(systemName: "person.badge.plus", label: "Invite a friend") {
                        Task { await store.presentInviteSheet() }
                    }
                    IconButton(systemName: "gearshape.fill", label: "Settings and diagnostics") {
                        showDiagnostics = true
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    private var notificationsOff: some View {
        Label("Notifications are off. Turn them on in Settings so you notice when it's Action!", systemImage: "bell.slash.fill")
            .font(.footnote)
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), tint: Theme.coral.opacity(0.3))
    }

    /// Dagens topplista som en rad med avatarer, bäst först, och sist vänner
    /// som inte delat tillbaka än. Tryck för hela listan och hur poängen räknas.
    @ViewBuilder
    private func leaderboard(_ board: DailyScoreboard, waiting: [FriendLink]) -> some View {
        if !board.actions.isEmpty || board.entries.contains(where: { !$0.isMe }) || !waiting.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Button { showScoreboard = true } label: {
                    HStack(spacing: 4) {
                        Text("Today's leaderboard")
                        Spacer()
                        Text("Show all")
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                ScrollView(.horizontal) {
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(board.entries) { entry in
                            Button { showScoreboard = true } label: {
                                LeaderboardAvatar(entry: entry)
                            }
                            .buttonStyle(.plain)
                        }
                        ForEach(waiting) { friend in
                            Button { showScoreboard = true } label: {
                                WaitingAvatar(friend: friend)
                            }
                            .buttonStyle(.plain)
                        }
                        Button {
                            Task { await store.presentInviteSheet() }
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "plus")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .frame(width: 58, height: 58)
                                    .scaGlass(in: Circle(), interactive: true)
                                Text("Invite")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(width: 64)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                // Avatarerna har fast bredd. Hela listan, ett tryck bort, följer alla textstorlekar.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
        }
    }

    @ViewBuilder
    private func section(_ title: LocalizedStringKey, posts: [FeedPost], scores: FeedScores, columns: Int, width: CGFloat) -> some View {
        if !posts.isEmpty {
            // Kant till kant på en vanlig telefon, rundade kort när det finns plats.
            let fullBleed = columns == 1 && width < 600
            VStack(alignment: .leading, spacing: 16) {
                Text(title)
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 20, alignment: .top), count: columns),
                    spacing: 32
                ) {
                    ForEach(posts) { post in
                        PostCardView(
                            post: post,
                            result: scores.result(for: post),
                            isLocked: !post.isMine && calendar.isDateInToday(post.takenAt) && !hasPostedToday,
                            fullBleed: fullBleed,
                            onUnlock: { showCamera = true }
                        )
                    }
                }
                .padding(.horizontal, fullBleed ? 0 : 16)
            }
            .frame(maxWidth: columns == 1 ? 600 : 1100)
            .frame(maxWidth: .infinity)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.on.rectangle.fill")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(Theme.gradient)
                .frame(width: 80, height: 80)
                .scaGlass(in: Circle())
            Text("No photos right now")
                .font(.title3.bold())
                .foregroundStyle(.white)
            Text("Photos stay up for 24 hours. Take a photo or invite a friend, and pull down to check for new ones.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button {
                Task { await store.presentInviteSheet() }
            } label: {
                Label("Invite a friend", systemImage: "person.badge.plus")
                    .font(.headline)
            }
            .scaSecondaryButton()
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .scaGlass(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    /// Flytande knapp i glas längst ner.
    private var captureButton: some View {
        Button { showCamera = true } label: {
            Label("Take a photo", systemImage: "camera.fill")
                .font(.headline)
                .padding(.horizontal, 12)
        }
        .scaPrimaryButton()
        .shadow(color: Theme.coral.opacity(0.35), radius: 24, y: 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    /// Demoläget kan öppna en skärm direkt, för skärmdumpar.
    private func openDemoScreen() {
        switch DemoMode.open {
        case "topplista": showScoreboard = true
        case "kamera", "granska": showCamera = true
        case "diagnostik": showDiagnostics = true
        default: break
        }
    }
}

/// En inbjudan gäller bara åt ett håll. Den som bjöd in dig ser inte dina
/// bilder och poäng förrän du bjuder in personen tillbaka, så startsidan
/// föreslår det så länge det inte är gjort.
private struct InviteBackCard: View {
    let name: String
    let onInvite: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Avatar(name: name, size: 40, ring: true)
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Invite \(name) back")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text("You can now see photos from \(name). Invite them back, or \(name) won't see your photos or your points.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // Sekundär knapp: kameraknappen längst ner är startsidans huvudknapp.
                Button(action: onInvite) {
                    Label("Invite \(name)", systemImage: "person.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .scaSecondaryButton()
            }
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.bold())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(16)
        .scaGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
