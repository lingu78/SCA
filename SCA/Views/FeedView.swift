import SwiftUI

struct FeedView: View {
    @EnvironmentObject private var store: CloudStore
    @EnvironmentObject private var signals: PhotoSignalScheduler
    @State private var showCamera = false
    @State private var showDiagnostics = false

    var body: some View {
        ScrollView {
            VStack(spacing: 32) {
                header
                if store.posts.isEmpty && !store.isRefreshing {
                    emptyState
                }
                ForEach(store.posts) { post in
                    PostCardView(post: post)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 120)
            .frame(maxWidth: 600)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .refreshable { await store.refreshFeed() }
        .background(Theme.background.ignoresSafeArea())
        .overlay {
            if store.isRefreshing && store.posts.isEmpty {
                ProgressView().tint(.white)
            }
        }
        .safeAreaInset(edge: .bottom) { captureButton }
        .task { await store.refreshFeed() }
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

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Wordmark()
                Spacer()
                HStack(spacing: 10) {
                    IconButton(systemName: "person.badge.plus", label: "Bjud in vän") {
                        Task { await store.presentInviteSheet() }
                    }
                    IconButton(systemName: "slider.horizontal.3", label: "Diagnostik") {
                        showDiagnostics = true
                    }
                }
            }
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).capitalized)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.secondaryText)
            if signals.authorization == .denied {
                Label("Notiser är avstängda. Slå på dem i Inställningar för att få bildsignalen.", systemImage: "bell.slash")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(.top, 8)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Circle()
                .fill(Theme.gradient)
                .frame(width: 88, height: 88)
                .overlay(
                    Image(systemName: "camera.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(.black)
                )
            Text("Inga bilder än")
                .font(.title3.bold())
                .foregroundStyle(.white)
            Text("Du får en signal 2–4 gånger om dagen. Ta en bild och bjud in en vän. Dra nedåt för att se nya bilder.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.secondaryText)
            Button {
                Task { await store.presentInviteSheet() }
            } label: {
                Label("Bjud in en vän", systemImage: "person.badge.plus")
            }
            .buttonStyle(SecondaryButtonStyle())
            .frame(maxWidth: 260)
        }
        .padding(.vertical, 48)
    }

    private var captureButton: some View {
        Button { showCamera = true } label: {
            Label("Ta en bild", systemImage: "camera.fill")
        }
        .buttonStyle(PrimaryButtonStyle())
        .frame(maxWidth: 420)
        .padding(.horizontal, 24)
        .padding(.top, 24)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(
            LinearGradient(colors: [.clear, .black.opacity(0.9), .black], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        )
    }
}
