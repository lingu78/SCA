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
            Color.black.ignoresSafeArea()
            if let captured {
                review(captured)
            } else {
                viewfinder
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.title2.bold())
                    .foregroundStyle(.white)
                    .padding()
            }
            .accessibilityLabel("Stäng")
        }
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }

    // MARK: - Sökare

    @ViewBuilder
    private var viewfinder: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 50)
            switch camera.state {
            case .running, .idle:
                ZStack(alignment: .topLeading) {
                    CameraPreview(previewLayer: camera.backPreviewLayer)
                        .aspectRatio(3 / 4, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                    CameraPreview(previewLayer: camera.frontPreviewLayer)
                        .frame(width: 110, height: 146)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.black, lineWidth: 2))
                        .padding(12)
                }
                .padding(.horizontal)
                Spacer()
                shutterButton(enabled: camera.state == .running) { await takeRealPhoto() }
            case .unsupported(let reason):
                message(reason)
                Button("Skapa testbild i stället") { Task { await takeTestPhoto() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(isWorking)
                Spacer()
            case .denied:
                message("Appen har inte tillgång till kameran. Slå på den i Inställningar > SCA.")
                Spacer()
            case .failed(let reason):
                message("Kameran kunde inte starta: \(reason)")
                Spacer()
            }
            if let errorText {
                Text(errorText).foregroundStyle(.red).font(.footnote).padding(.horizontal)
            }
        }
        .padding(.bottom, 30)
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding()
    }

    private func shutterButton(enabled: Bool, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Circle()
                .strokeBorder(.white, lineWidth: 5)
                .background(Circle().fill(isWorking ? Color.gray : Color.white.opacity(0.25)))
                .frame(width: 80, height: 80)
        }
        .disabled(!enabled || isWorking)
        .accessibilityLabel("Ta bild")
    }

    // MARK: - Granska och dela

    private func review(_ post: CapturedPost) -> some View {
        VStack(spacing: 16) {
            Spacer(minLength: 50)
            DualImageView(main: post.backImage, inset: post.frontImage)
                .padding(.horizontal)

            Label(
                post.leftoverMetadata.isEmpty
                    ? "Metadata borttagen (ingen plats eller telefonmodell)"
                    : "Metadata kvar: \(post.leftoverMetadata.joined(separator: ", "))",
                systemImage: post.leftoverMetadata.isEmpty ? "checkmark.shield" : "exclamationmark.shield"
            )
            .font(.caption)
            .foregroundStyle(post.leftoverMetadata.isEmpty ? Color.green : Color.orange)

            TextField("Bildtext (valfri)", text: $caption)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)

            if let errorText {
                Text(errorText).foregroundStyle(.red).font(.footnote).padding(.horizontal)
            }

            HStack(spacing: 16) {
                Button("Ta om") {
                    captured = nil
                    errorText = nil
                }
                .buttonStyle(.bordered)
                .tint(.white)

                Button {
                    Task { await upload(post) }
                } label: {
                    if isWorking {
                        ProgressView()
                    } else {
                        Text("Dela med vännerna")
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .disabled(isWorking)
            Spacer()
        }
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
