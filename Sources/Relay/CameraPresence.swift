import AVFoundation
import Vision

/// Detects on this Mac whether the user is at the screen and facing it.
/// Frames are analysed in memory and never stored or sent anywhere.
final class CameraPresence: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    /// true: facing the screen, false: away or turned away, nil: camera cannot tell.
    var onReading: ((Bool?) -> Void)?
    var onFailure: ((String) -> Void)?

    /// Head turned further than this (about 35°) counts as looking elsewhere,
    /// for example at a second screen or a phone.
    static let maxYaw = 0.6

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "relay.camera")
    private var configured = false
    private var lastAnalysis = Date.distantPast
    private var observer: NSObjectProtocol?

    static func requestAccess() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }

    func start() throws {
        if !configured {
            guard let device = AVCaptureDevice.default(for: .video) else {
                throw NSError(domain: "Relay", code: 1, userInfo: [NSLocalizedDescriptionKey: "No camera is available."])
            }
            let input = try AVCaptureDeviceInput(device: device)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            session.beginConfiguration()
            session.sessionPreset = .medium
            guard session.canAddInput(input), session.canAddOutput(output) else {
                session.commitConfiguration()
                throw NSError(domain: "Relay", code: 2, userInfo: [NSLocalizedDescriptionKey: "The camera could not be configured."])
            }
            session.addInput(input)
            session.addOutput(output)
            session.commitConfiguration()
            observer = NotificationCenter.default.addObserver(
                forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil
            ) { [weak self] _ in
                self?.onReading?(nil)
                self?.onFailure?("The camera stopped. Automatic switching is paused.")
            }
            configured = true
        }
        queue.async { [session] in if !session.isRunning { session.startRunning() } }
    }

    func stop() {
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastAnalysis) >= 0.25 else { return }
        lastAnalysis = now
        let request = VNDetectFaceRectanglesRequest()
        do {
            try VNImageRequestHandler(cmSampleBuffer: sampleBuffer, orientation: .up).perform([request])
            let facing = (request.results ?? []).contains { face in
                // Ignore faint or small faces: people far behind you, photos, reflections.
                guard face.confidence >= 0.6, face.boundingBox.height >= 0.12 else { return false }
                guard let yaw = face.yaw?.doubleValue else { return true }
                return abs(yaw) < Self.maxYaw
            }
            onReading?(facing)
        } catch {
            onReading?(nil)
        }
    }
}
