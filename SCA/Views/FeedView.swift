import SwiftUI

struct FeedView: View {
    @EnvironmentObject private var store: CloudStore
    @State private var showCamera = false
    @State private var showDiagnostics = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 24) {
                    if store.posts.isEmpty && !store.isRefreshing {
                        emptyState
                    }
                    ForEach(store.posts) { post in
                        PostCardView(post: post)
                    }
                }
                .padding()
            }
            .refreshable { await store.refreshFeed() }
            .navigationTitle("Idag")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showDiagnostics = true } label: {
                        Image(systemName: "stethoscope")
                    }
                    .accessibilityLabel("Diagnostik")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await store.presentInviteSheet() } } label: {
                        Image(systemName: "person.badge.plus")
                    }
                    .accessibilityLabel("Bjud in vän")
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button { showCamera = true } label: {
                    Label("Ta dagens bild", systemImage: "camera.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .padding()
                .background(.bar)
            }
            .overlay {
                if store.isRefreshing && store.posts.isEmpty {
                    ProgressView()
                }
            }
        }
        .task { await store.refreshFeed() }
        .fullScreenCover(isPresented: $showCamera) {
            CameraView()
        }
        .sheet(isPresented: $showDiagnostics) {
            DiagnosticsView()
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "Inga bilder än",
            systemImage: "photo.on.rectangle.angled",
            description: Text("Ta en bild, och bjud in en vän med knappen uppe till höger. Dra nedåt för att uppdatera.")
        )
        .padding(.top, 60)
    }
}
