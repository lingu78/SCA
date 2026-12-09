@preconcurrency import AVFoundation
import UIKit

/// Styr AVCaptureMultiCamSession med bakre och främre kamera samtidigt.
/// Varje kamera har en egen förhandsvisning och en egen fotoutgång,
/// så båda bilderna kan tas i samma ögonblick.
final class DualCameraController: NSObject, ObservableObject {
    enum State: Equatable {
        case idle
        case running
        case unsupported(String)
        case denied
        case failed(String)
    }

    @Published private(set) var state: State = .idle

    /// Skapas bara på enheter som stöder multicam (inte i simulatorn).
    private let multiCamSession: AVCaptureMultiCamSession?
    let backPreviewLayer: AVCaptureVideoPreviewLayer
    let frontPreviewLayer: AVCaptureVideoPreviewLayer
    private var session: AVCaptureMultiCamSession { multiCamSession! }

    private let backOutput = AVCapturePhotoOutput()
    private let frontOutput = AVCapturePhotoOutput()
    private let sessionQueue = DispatchQueue(label: "sca.camera.session")
    private var isConfigured = false

    /// Räknar ut rätt rotation per kamera. Fram- och bakkameran sitter olika
    /// i telefonen, så samma fasta vinkel ger en uppochnedvänd frambild.
    private var rotationCoordinators: [AVCaptureDevice.Position: AVCaptureDevice.RotationCoordinator] = [:]
    private var photoConnections: [AVCaptureDevice.Position: AVCaptureConnection] = [:]
    private var previewConnections: [AVCaptureDevice.Position: AVCaptureConnection] = [:]
    private var rotationObservations: [NSKeyValueObservation] = []

    override init() {
        if AVCaptureMultiCamSession.isMultiCamSupported {
            let session = AVCaptureMultiCamSession()
            multiCamSession = session
            backPreviewLayer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
            frontPreviewLayer = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
        } else {
            multiCamSession = nil
            backPreviewLayer = AVCaptureVideoPreviewLayer()
            frontPreviewLayer = AVCaptureVideoPreviewLayer()
        }
        backPreviewLayer.videoGravity = .resizeAspectFill
        frontPreviewLayer.videoGravity = .resizeAspectFill
        super.init()
    }

    // MARK: - Start och stopp

    func start() {
        guard multiCamSession != nil else {
            setState(.unsupported(String(localized: "Dual camera isn't supported here (for example in the simulator).")))
            return
        }
        // Nyare simulatorer säger att flera kameror stöds men har inga kameror.
        guard AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil,
              AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) != nil else {
            setState(.unsupported(String(localized: "No camera found here (for example in the simulator).")))
            return
        }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                if granted { self?.configureAndRun() } else { self?.setState(.denied) }
            }
        default:
            setState(.denied)
        }
    }

    func stop() {
        guard let multiCamSession else { return }
        sessionQueue.async {
            if multiCamSession.isRunning { multiCamSession.stopRunning() }
        }
    }

    private func configureAndRun() {
        sessionQueue.async { [self] in
            if !isConfigured {
                do {
                    try configure()
                    isConfigured = true
                } catch {
                    setState(.failed(error.localizedDescription))
                    return
                }
            }
            session.startRunning()
            applyRotation(for: .back)
            applyRotation(for: .front)
            setState(session.isRunning ? .running : .failed(String(localized: "The camera didn't start.")))
        }
    }

    private func setState(_ newState: State) {
        DispatchQueue.main.async { self.state = newState }
    }

    // MARK: - Konfiguration (följer Apples exempel AVMultiCamPiP)

    private struct SetupError: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    private func configure() throws {
        session.beginConfiguration()
        do {
            try addCamera(position: .back, output: backOutput, previewLayer: backPreviewLayer)
            try addCamera(position: .front, output: frontOutput, previewLayer: frontPreviewLayer)
        } catch {
            session.commitConfiguration()
            throw error
        }
        session.commitConfiguration()

        // Två kameror kan kräva mer än hårdvaran klarar. Sänk i så fall
        // upplösningen tills kostnaden är under 1.0.
        if session.hardwareCost > 1.0 {
            session.beginConfiguration()
            reduceFormats()
            session.commitConfiguration()
        }
        if session.hardwareCost > 1.0 {
            let cost = String(format: "%.2f", session.hardwareCost)
            throw SetupError(String(localized: "The hardware cost is too high (\(cost)).", comment: "A number like 1.25"))
        }
    }

    private func addCamera(
        position: AVCaptureDevice.Position,
        output: AVCapturePhotoOutput,
        previewLayer: AVCaptureVideoPreviewLayer
    ) throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else {
            throw SetupError(position == .back
                ? String(localized: "Couldn't find the back camera.")
                : String(localized: "Couldn't find the front camera."))
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else { throw SetupError(String(localized: "Couldn't add the camera input.")) }
        session.addInputWithNoConnections(input)

        guard let port = input.ports(
            for: .video, sourceDeviceType: device.deviceType, sourceDevicePosition: position
        ).first else {
            throw SetupError(String(localized: "The camera has no video port."))
        }

        guard session.canAddOutput(output) else { throw SetupError(String(localized: "Couldn't add the photo output.")) }
        session.addOutputWithNoConnections(output)

        let photoConnection = AVCaptureConnection(inputPorts: [port], output: output)
        guard session.canAddConnection(photoConnection) else { throw SetupError(String(localized: "Couldn't connect the photo output.")) }
        session.addConnection(photoConnection)
        photoConnections[position] = photoConnection

        let previewConnection = AVCaptureConnection(inputPort: port, videoPreviewLayer: previewLayer)
        guard session.canAddConnection(previewConnection) else { throw SetupError(String(localized: "Couldn't connect the preview.")) }
        session.addConnection(previewConnection)
        previewConnections[position] = previewConnection

        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        rotationCoordinators[position] = coordinator
        applyRotation(for: position)
        // Följ med när skärmen vrids (liggande läge, utfälld skärm).
        rotationObservations.append(
            coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] _, _ in
                self?.sessionQueue.async { self?.applyRotation(for: position) }
            }
        )
    }

    /// Sätter förhandsvisningens och fotots rotation från kamerans RotationCoordinator.
    private func applyRotation(for position: AVCaptureDevice.Position) {
        guard let coordinator = rotationCoordinators[position] else { return }
        if let preview = previewConnections[position] {
            let angle = coordinator.videoRotationAngleForHorizonLevelPreview
            if preview.isVideoRotationAngleSupported(angle) { preview.videoRotationAngle = angle }
        }
        if let photo = photoConnections[position] {
            let angle = coordinator.videoRotationAngleForHorizonLevelCapture
            if photo.isVideoRotationAngleSupported(angle) { photo.videoRotationAngle = angle }
        }
    }

    /// Välj det minsta formatet som stöder multicam för varje kamera.
    private func reduceFormats() {
        for input in session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }) {
            let device = input.device
            let candidates = device.formats
                .filter(\.isMultiCamSupported)
                .sorted {
                    let a = $0.formatDescription.dimensions, b = $1.formatDescription.dimensions
                    return Int(a.width) * Int(a.height) < Int(b.width) * Int(b.height)
                }
            // Välj ett format runt 1920 bredd om det finns, annars det minsta.
            let preferred = candidates.first { $0.formatDescription.dimensions.width >= 1920 } ?? candidates.first
            guard let format = preferred else { continue }
            do {
                try device.lockForConfiguration()
                device.activeFormat = format
                device.unlockForConfiguration()
            } catch {
                continue
            }
        }
    }

    // MARK: - Ta bild

    struct CapturedPair {
        let back: Data
        let front: Data
    }

    /// Tar en bild med båda kamerorna samtidigt och returnerar rådata (med metadata,
    /// som ImageSanitizer sedan tar bort).
    func capturePair() async throws -> CapturedPair {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                self.applyRotation(for: .back)
                self.applyRotation(for: .front)
                done.resume()
            }
        }
        async let back = capture(with: backOutput)
        async let front = capture(with: frontOutput)
        return try await CapturedPair(back: back, front: front)
    }

    private func capture(with output: AVCapturePhotoOutput) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            let delegate = PhotoCaptureDelegate(continuation: continuation)
            sessionQueue.async {
                let settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
                output.capturePhoto(with: settings, delegate: delegate)
            }
        }
    }
}

/// Håller sig själv vid liv tills bilden är klar, eftersom AVCapturePhotoOutput
/// bara har en svag referens till sin delegat.
private final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private var continuation: CheckedContinuation<Data, Error>?
    private var keepAlive: PhotoCaptureDelegate?

    init(continuation: CheckedContinuation<Data, Error>) {
        self.continuation = continuation
        super.init()
        keepAlive = self
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            continuation?.resume(throwing: error)
        } else if let data = photo.fileDataRepresentation() {
            continuation?.resume(returning: data)
        } else {
            continuation?.resume(throwing: CocoaError(.fileReadCorruptFile))
        }
        continuation = nil
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        // Om fotot av någon anledning aldrig processades.
        if let continuation {
            continuation.resume(throwing: error ?? CocoaError(.userCancelled))
            self.continuation = nil
        }
        keepAlive = nil
    }
}
