import SwiftUI

struct PostCardView: View {
    let post: FeedPost
    @State private var swapped = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(post.isMine ? "Du" : post.authorName)
                    .font(.headline)
                Spacer()
                Text(post.takenAt, format: .dateTime.day().month().hour().minute())
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            DualImageView(
                main: swapped ? post.frontImage : post.backImage,
                inset: swapped ? post.backImage : post.frontImage
            )
            .onTapGesture { swapped.toggle() }

            if let caption = post.caption {
                Text(caption)
            }

            encryptionBadge
        }
    }

    @ViewBuilder
    private var encryptionBadge: some View {
        switch post.encryption {
        case .ok:
            Label(
                post.isMine ? "Krypterad" : "Krypterade fält lästa från väns zon",
                systemImage: "lock.fill"
            )
            .font(.caption)
            .foregroundStyle(.green)
        case .failed(let reason):
            Label("Krypteringstest misslyckades: \(reason)", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        }
    }
}

/// Stor bild med den andra kamerans bild som en liten ruta i hörnet.
struct DualImageView: View {
    let main: UIImage?
    let inset: UIImage?

    var body: some View {
        ZStack(alignment: .topLeading) {
            imageOrPlaceholder(main)
                .aspectRatio(3 / 4, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16))

            imageOrPlaceholder(inset)
                .frame(width: 110, height: 146)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.black, lineWidth: 2))
                .padding(12)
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
                .fill(.quaternary)
                .overlay(Image(systemName: "lock.slash").foregroundStyle(.secondary))
        }
    }
}
