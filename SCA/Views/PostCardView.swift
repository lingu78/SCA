import SwiftUI

struct PostCardView: View {
    let post: FeedPost
    @State private var swapped = false

    private var isEncryptionOK: Bool {
        if case .ok = post.encryption { return true } else { return false }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Avatar(name: post.authorName)
                VStack(alignment: .leading, spacing: 2) {
                    Text(post.isMine ? "Du" : post.authorName)
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(timeText)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Image(systemName: isEncryptionOK ? "lock.fill" : "exclamationmark.triangle.fill")
                    .font(.caption.bold())
                    .foregroundStyle(isEncryptionOK ? Theme.accent : Theme.coral)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.08)))
                    .accessibilityLabel(isEncryptionOK ? "Krypterad" : "Krypteringen misslyckades")
            }

            DualImageView(
                main: swapped ? post.frontImage : post.backImage,
                inset: swapped ? post.backImage : post.frontImage
            )
            .onTapGesture {
                withAnimation(.spring(duration: 0.3)) { swapped.toggle() }
            }

            if let caption = post.caption {
                Text(caption)
                    .foregroundStyle(.white)
            }

            if case .failed(let reason) = post.encryption {
                Text(reason)
                    .font(.caption)
                    .foregroundStyle(Theme.coral)
            }
        }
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
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(alignment: .topLeading) {
                GeometryReader { proxy in
                    let width = proxy.size.width * 0.3
                    imageOrPlaceholder(inset)
                        .frame(width: width, height: width * 4 / 3)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(.black, lineWidth: 3)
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
