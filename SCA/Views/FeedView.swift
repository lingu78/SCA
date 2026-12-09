import SwiftUI

/// Startsidan: signalkortet överst, dagens vänner, och flödet indelat i dagar.
struct FeedView: View {
    @EnvironmentObject private var store: CloudStore
    @EnvironmentObject private var signals: PhotoSignalScheduler
    @AppStorage("displayName") private var displayName = ""
    @State private var showCamera = false
    @State private var showDiagnostics = false

    private var calendar: Calendar { .current }

    private var hasPostedToday: Bool {
        store.posts.contains { $0.isMine && calendar.isDateInToday($0.takenAt) }
    }

    private var hasPostedSinceLatestSignal: Bool {
        guard let latest = signals.latestSignal() else { return false }
        return store.posts.contains { $0.isMine && $0.takenAt >= latest }
    }

    /// Signalen gick nyss och du har inte delat: kortet visar då sin egen knapp.
    private var isSignalLive: Bool {
        guard let latest = signals.latestSignal() else { return false }
        return Date.now.timeIntervalSince(latest) < PhotoSignalSchedule.onTimeSeconds && !hasPostedSinceLatestSignal
    }

    /// Låsta vänbilder har en egen knapp, så den flytande döljs då.
    private var hasLockedPosts: Bool {
        !hasPostedToday && todaysPosts.contains { !$0.isMine }
    }

    private var todaysPosts: [FeedPost] { store.posts.filter { calendar.isDateInToday($0.takenAt) } }
    private var earlierPosts: [FeedPost] { store.posts.filter { !calendar.isDateInToday($0.takenAt) } }

    var body: some View {
        GeometryReader { geo in
            let columns = geo.size.width >= 700 ? 2 : 1
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 24) {
                        header
                        SignalCardView(hasPostedSinceLatestSignal: hasPostedSinceLatestSignal) { showCamera = true }
                        if signals.authorization == .denied {
                            notificationsOff
                        }
                        friendsStrip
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
                        section("Idag", posts: todaysPosts, columns: columns, width: geo.size.width)
                        section("Tidigare", posts: earlierPosts, columns: columns, width: geo.size.width)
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
            .safeAreaInset(edge: .bottom) {
                if !isSignalLive && !hasLockedPosts { captureButton }
            }
        }
        .task { await store.refreshFeed() }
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
    }

    // MARK: - Delar

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Wordmark(size: 30)
                Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            GlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    IconButton(systemName: "person.badge.plus", label: "Bjud in vän") {
                        Task { await store.presentInviteSheet() }
                    }
                    IconButton(systemName: "gearshape.fill", label: "Inställningar och diagnostik") {
                        showDiagnostics = true
                    }
                }
            }
        }
        .padding(.top, 8)
    }

    private var notificationsOff: some View {
        Label("Notiser är avstängda. Slå på dem i Inställningar för att få signalen.", systemImage: "bell.slash.fill")
            .font(.footnote)
            .foregroundStyle(.white)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), tint: Theme.coral.opacity(0.3))
    }

    /// Vilka som delat idag, som en rad med avatarer.
    @ViewBuilder
    private var friendsStrip: some View {
        let names = uniqueNames(todaysPosts)
        if !names.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Har delat idag")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Theme.secondaryText)
                ScrollView(.horizontal) {
                    HStack(spacing: 16) {
                        ForEach(names, id: \.self) { name in
                            VStack(spacing: 6) {
                                Avatar(name: name, size: 52, ring: true)
                                Text(name == displayName ? "Du" : name)
                                    .font(.caption)
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            .frame(width: 64)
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
                                Text("Bjud in")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            .frame(width: 64)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 2)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String, posts: [FeedPost], columns: Int, width: CGFloat) -> some View {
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
                            lateness: signals.lateness(of: post.takenAt),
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
            Text("Inga bilder just nu")
                .font(.title3.bold())
                .foregroundStyle(.white)
            Text("Bilderna syns i 24 timmar. Ta en bild eller bjud in en vän, och dra nedåt för att hämta nya.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button {
                Task { await store.presentInviteSheet() }
            } label: {
                Label("Bjud in en vän", systemImage: "person.badge.plus")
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
            Label("Ta en bild", systemImage: "camera.fill")
                .font(.headline)
                .padding(.horizontal, 12)
        }
        .scaPrimaryButton()
        .shadow(color: Theme.coral.opacity(0.35), radius: 24, y: 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
    }

    private func uniqueNames(_ posts: [FeedPost]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        // Äldst först, så att den som delade först står först.
        for post in posts.reversed() {
            let name = post.isMine ? displayName : post.authorName
            if seen.insert(name).inserted { result.append(name) }
        }
        return result
    }
}
