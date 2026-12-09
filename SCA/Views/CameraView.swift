import SwiftUI

struct CameraView: View {
    @EnvironmentObject private var store: CloudStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = DualCameraController()

    @State private var captured: CapturedPost?
    @State private var caption = ""
    @State private var isWorking = false
    @State private var errorText: String?

    /// Bilderna efter att metadata tagits bort, redo att krypteras och laddas upp.
    struct CapturedPost {
        let backJPEG: Data
        let frontJPEG: Data
        let backImage: UIImage
        let frontImage: UIImage
        let takenAt: Date
        let leftoverMetadata: [String]
    }

    var body: some View {
        ZStack {
            AmbientBackground(intensity: 0.6)
            VStack(spacing: 20) {
                topBar
                if let captured {
                    review(captured)
                } else {
                    viewfinder
                }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }

    private var topBar: some View {
        HStack {
            IconButton(systemName: "xmark", label: "Stäng") { dismiss() }
            Spacer()
            Text(captured == nil ? "Ta din bild" : "Dela med vännerna?")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .scaGlass(in: Capsule())
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.top, 8)
    }

    // MARK: - Sökare

    @ViewBuilder
    private var viewfinder: some View {
        switch camera.state {
        case .running, .idle:
            Spacer(minLength: 0)
            CameraPreview(previewLayer: camera.backPreviewLayer)
                .aspectRatio(3 / 4, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(alignment: .topLeading) {
                    GeometryReader { proxy in
                        let width = proxy.size.width * 0.3
                        CameraPreview(previewLayer: camera.frontPreviewLayer)
                            .frame(width: width, height: width * 4 / 3)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.85), lineWidth: 2))
                            .padding(14)
                    }
                }
            Spacer(minLength: 0)
            errorLine
            shutterButton(enabled: camera.state == .running) { await takeRealPhoto() }
        case .unsupported(let reason):
            Spacer()
            message(reason, icon: "camera.badge.ellipsis")
            Button { Task { await takeTestPhoto() } } label: {
                Text("Skapa testbild i stället")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
            }
            .scaPrimaryButton()
            .disabled(isWorking)
            errorLine
            Spacer()
        case .denied:
            Spacer()
            message("Appen har inte tillgång till kameran. Slå på den i Inställningar > SCA.", icon: "camera.fill")
            Spacer()
        case .failed(let reason):
            Spacer()
            message("Kameran kunde inte starta.\n\(reason)", icon: "exclamationmark.triangle")
            Spacer()
        }
    }

    @ViewBuilder
    private var errorLine: some View {
        if let errorText {
            Text(errorText)
                .font(.footnote)
                .foregroundStyle(Theme.coral)
                .multilineTextAlignment(.center)
        }
    }

    private func message(_ text: String, icon: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(Theme.gradient)
            Text(text)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
        }
    }

    private func shutterButton(enabled: Bool, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            ZStack {
                if isWorking {
                    ProgressView().tint(.white)
                } else {
                    Circle()
                        .fill(Theme.gradient)
                        .frame(width: 66, height: 66)
                }
            }
            .frame(width: 88, height: 88)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .scaGlass(in: Circle(), interactive: true)
        .disabled(!enabled || isWorking)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityLabel("Ta bild")
        .padding(.bottom, 8)
    }

    // MARK: - Granska och dela

    @ViewBuilder
    private func review(_ post: CapturedPost) -> some View {
        Spacer(minLength: 0)
        DualImageView(main: post.backImage, inset: post.frontImage)

        Label(
            post.leftoverMetadata.isEmpty
                ? "Plats och telefonmodell borttagna"
                : "Metadata kvar: \(post.leftoverMetadata.joined(separator: ", "))",
            systemImage: post.leftoverMetadata.isEmpty ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
        )
        .font(.caption)
        .foregroundStyle(post.leftoverMetadata.isEmpty ? Theme.secondaryText : Theme.coral)

        ThemedTextField(placeholder: "Skriv något (valfritt)", text: $caption)

        errorLine
        Spacer(minLength: 0)

        GlassGroup(spacing: 12) {
            HStack(spacing: 12) {
                Button {
                    captured = nil
                    errorText = nil
                } label: {
                    Label("Ta om", systemImage: "arrow.counterclockwise")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .scaSecondaryButton()

                Button {
                    Task { await upload(post) }
                } label: {
                    Group {
                        if isWorking {
                            ProgressView().tint(.black)
                        } else {
                            Label("Dela", systemImage: "paperplane.fill")
                        }
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                }
                .scaPrimaryButton()
            }
        }
        .disabled(isWorking)
    }

    // MARK: - Åtgärder

    private func takeRealPhoto() async {
        isWorking = true
        defer { isWorking = false }
        errorText = nil
        do {
            let takenAt = Date()
            let pair = try await camera.capturePair()
            try prepare(backRaw: pair.back, frontRaw: pair.front, takenAt: takenAt)
        } catch {
            errorText = "Kunde inte ta bilden: \(error.localizedDescription)"
        }
    }

    private func takeTestPhoto() async {
        isWorking = true
        defer { isWorking = false }
        errorText = nil
        let hue = CGFloat.random(in: 0...1)
        let back = ImageSanitizer.testImage(label: "Bak", size: CGSize(width: 1536, height: 2048), hue: hue)
        let front = ImageSanitizer.testImage(label: "Fram", size: CGSize(width: 768, height: 1024), hue: 1 - hue)
        guard let backData = back.jpegData(compressionQuality: 0.9), let frontData = front.jpegData(compressionQuality: 0.9) else {
            errorText = "Kunde inte skapa testbild."
            return
        }
        do {
            try prepare(backRaw: backData, frontRaw: frontData, takenAt: Date())
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func prepare(backRaw: Data, frontRaw: Data, takenAt: Date) throws {
        guard
            let backJPEG = ImageSanitizer.cleanJPEG(from: backRaw, maxDimension: AppConfig.backImageMaxDimension, quality: AppConfig.jpegQuality),
            let frontJPEG = ImageSanitizer.cleanJPEG(from: frontRaw, maxDimension: AppConfig.frontImageMaxDimension, quality: AppConfig.jpegQuality),
            let backImage = UIImage(data: backJPEG),
            let frontImage = UIImage(data: frontJPEG)
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        let leftovers = ImageSanitizer.sensitiveMetadata(in: backJPEG) + ImageSanitizer.sensitiveMetadata(in: frontJPEG)
        captured = CapturedPost(
            backJPEG: backJPEG,
            frontJPEG: frontJPEG,
            backImage: backImage,
            frontImage: frontImage,
            takenAt: takenAt,
            leftoverMetadata: Array(Set(leftovers)).sorted()
        )
    }

    private func upload(_ post: CapturedPost) async {
        isWorking = true
        defer { isWorking = false }
        errorText = nil
        do {
            try await store.upload(back: post.backJPEG, front: post.frontJPEG, caption: caption, takenAt: post.takenAt)
            dismiss()
        } catch {
            errorText = "Uppladdningen misslyckades: \(error.localizedDescription)"
            store.note("FEL vid uppladdning: \(error)")
        }
    }
}
