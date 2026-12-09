import SwiftUI

struct CameraView: View {
    @EnvironmentObject private var store: CloudStore
    @EnvironmentObject private var signals: PhotoSignalScheduler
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
        GeometryReader { geo in
            let wide = geo.size.width > geo.size.height
            let insetWidth = min(geo.size.width, geo.size.height) * (wide ? 0.22 : 0.3)
            ZStack {
                background(insetWidth: insetWidth, safe: geo.safeAreaInsets)
                    .ignoresSafeArea()
                    .ignoresSafeArea(.keyboard)
                controls(wide: wide)
            }
        }
        .background(Color.black)
        .statusBarHidden()
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
        .task {
            // Demoläget kan visa granskningen direkt, för skärmdumpar.
            if DemoMode.open == "granska", captured == nil { await takeTestPhoto() }
        }
    }

    // MARK: - Helskärm

    /// Sökaren eller den tagna bilden, kant till kant.
    @ViewBuilder
    private func background(insetWidth: CGFloat, safe: EdgeInsets) -> some View {
        if let captured {
            fullBleed(Image(uiImage: captured.backImage).resizable().scaledToFill())
                .overlay(alignment: .topLeading) {
                    inset(Image(uiImage: captured.frontImage).resizable().scaledToFill(), width: insetWidth, safe: safe)
                }
                .overlay(alignment: .bottom) { scrim }
        } else {
            switch camera.state {
            case .running, .idle:
                fullBleed(CameraPreview(previewLayer: camera.backPreviewLayer))
                    .overlay(alignment: .topLeading) {
                        inset(CameraPreview(previewLayer: camera.frontPreviewLayer), width: insetWidth, safe: safe)
                    }
                    .overlay(alignment: .bottom) { scrim }
            default:
                AmbientBackground(intensity: 0.6)
            }
        }
    }

    private func fullBleed<V: View>(_ view: V) -> some View {
        Color.black.overlay(view).clipped()
    }

    /// Den andra kamerans ruta, under toppraden.
    private func inset<V: View>(_ view: V, width: CGFloat, safe: EdgeInsets) -> some View {
        Color.clear.overlay(view)
            .frame(width: width, height: width * 4 / 3)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(.white.opacity(0.85), lineWidth: 2))
            .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            .padding(.top, safe.top + 72)
            .padding(.leading, safe.leading + 16)
    }

    /// Mörk toning nertill så att knappar och text syns mot ljusa bilder.
    private var scrim: some View {
        LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
            .frame(height: 260)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private func controls(wide: Bool) -> some View {
        VStack(spacing: 0) {
            topBar
            if let captured {
                Spacer(minLength: 0)
                reviewPanel(captured)
                    .frame(maxWidth: wide ? 380 : 560)
                    .frame(maxWidth: .infinity, alignment: wide ? .trailing : .center)
            } else {
                switch camera.state {
                case .running, .idle:
                    Spacer(minLength: 0)
                    if wide {
                        HStack {
                            Spacer()
                            VStack(spacing: 12) {
                                errorLine
                                shutterButton(enabled: camera.state == .running) { await takeRealPhoto() }
                            }
                        }
                        Spacer(minLength: 0)
                    } else {
                        errorLine.padding(.bottom, 12)
                        shutterButton(enabled: camera.state == .running) { await takeRealPhoto() }
                    }
                default:
                    Spacer()
                    stateMessage
                        .frame(maxWidth: 460)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }

    private var topBar: some View {
        HStack {
            IconButton(systemName: "xmark", label: "Close") { dismiss() }
            Spacer()
            TimelineView(.periodic(from: .now, by: 1)) { context in
                title(now: context.date)
                    .font(.headline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .scaGlass(in: Capsule(), tint: livePoints(now: context.date) == nil ? nil : Theme.coral.opacity(0.3))
            }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .padding(.top, 8)
    }

    /// Under Action! visar rubriken poängen du får just nu, och den sjunker.
    @ViewBuilder
    private func title(now: Date) -> some View {
        if captured != nil {
            Text("Share with your friends?")
        } else if let points = livePoints(now: now) {
            Label("Action! · \(points) pts", systemImage: "bolt.fill")
                .monospacedDigit()
                .contentTransition(.numericText(countsDown: true))
                .animation(.snappy, value: points)
        } else {
            Text("Take your photo")
        }
    }

    /// Poängen en bild tagen nu ger, medan de sjunker efter Action!. Nil när
    /// det inte är Action!, eller om du redan tagit en bild till den.
    private func livePoints(now: Date) -> Int? {
        guard let latest = signals.latestSignal(before: now) else { return nil }
        let elapsed = now.timeIntervalSince(latest)
        guard elapsed < ActionScore.decayEnd,
              !store.posts.contains(where: { $0.isMine && $0.takenAt >= latest })
        else { return nil }
        return ActionScore.points(delay: elapsed)
    }

    // MARK: - Lägen utan sökare

    @ViewBuilder
    private var stateMessage: some View {
        switch camera.state {
        case .unsupported(let reason):
            VStack(spacing: 20) {
                message(reason, icon: "camera.badge.ellipsis")
                Button { Task { await takeTestPhoto() } } label: {
                    Text("Create a test photo instead")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .scaPrimaryButton()
                .disabled(isWorking)
                errorLine
            }
        case .denied:
            message(String(localized: "The app doesn't have access to the camera. Turn it on in Settings > SCA."), icon: "camera.fill")
        case .failed(let reason):
            message(String(localized: "The camera couldn't start.\n\(reason)"), icon: "exclamationmark.triangle")
        default:
            EmptyView()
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
        .accessibilityLabel("Take photo")
        .padding(.bottom, 8)
    }

    // MARK: - Granska och dela

    /// Panel i glas över den tagna bilden.
    private func reviewPanel(_ post: CapturedPost) -> some View {
        VStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                pointsPreview(post, now: context.date)
            }

            Label(
                post.leftoverMetadata.isEmpty
                    ? "Location and phone model removed"
                    : "Metadata left: \(post.leftoverMetadata.joined(separator: ", "))",
                systemImage: post.leftoverMetadata.isEmpty ? "checkmark.shield.fill" : "exclamationmark.shield.fill"
            )
            .font(.caption)
            .foregroundStyle(post.leftoverMetadata.isEmpty ? .white.opacity(0.8) : Theme.coral)

            ThemedTextField(placeholder: "Write something (optional)", text: $caption)

            errorLine

            GlassGroup(spacing: 12) {
                HStack(spacing: 12) {
                    Button {
                        captured = nil
                        errorText = nil
                    } label: {
                        Label("Retake", systemImage: "arrow.counterclockwise")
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
                                Label("Share", systemImage: "paperplane.fill")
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
        .padding(16)
        .scaGlass(in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    /// Vad bilden ger om du delar den nu. Poängen räknas från när bilden togs,
    /// men väntar du mer än två minuter med att dela börjar de sjunka.
    @ViewBuilder
    private func pointsPreview(_ post: CapturedPost, now: Date) -> some View {
        if let preview = FeedScores.preview(takenAt: post.takenAt, posts: store.posts, signals: signals, now: now) {
            let time = preview.result.action.formatted(date: .omitted, time: .shortened)
            if preview.counts {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Label("\(preview.result.points) pts", systemImage: preview.result.isOnTime ? "bolt.fill" : "clock")
                        .font(.system(size: 28, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.gradient)
                        .contentTransition(.numericText(countsDown: true))
                        .animation(.snappy, value: preview.result.points)
                    Text("\(ActionScore.delayText(preview.result.delay)) after Action! \(time)")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(preview.result.points) points, \(ActionScore.spokenDelay(preview.result.delay)) after Action!")
            } else {
                Label("Extra photo. You already have the points for Action! \(time).", systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.8))
            }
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
            errorText = String(localized: "Couldn't take the photo: \(error.localizedDescription)")
        }
    }

    private func takeTestPhoto() async {
        isWorking = true
        defer { isWorking = false }
        errorText = nil
        let hue = CGFloat.random(in: 0...1)
        let back = ImageSanitizer.testImage(label: String(localized: "Back", comment: "Big label on the test photo from the back camera (simulator only)"), size: CGSize(width: 1536, height: 2048), hue: hue)
        let front = ImageSanitizer.testImage(label: String(localized: "Front", comment: "Big label on the test photo from the front camera (simulator only)"), size: CGSize(width: 768, height: 1024), hue: 1 - hue)
        guard let backData = back.jpegData(compressionQuality: 0.9), let frontData = front.jpegData(compressionQuality: 0.9) else {
            errorText = String(localized: "Couldn't create a test photo.")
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
            errorText = String(localized: "Upload failed: \(error.localizedDescription)")
            store.note("FEL vid uppladdning: \(error)")
        }
    }
}
