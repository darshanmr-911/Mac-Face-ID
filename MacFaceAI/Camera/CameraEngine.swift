import AVFoundation
import Foundation
import os

enum CameraStatus: Equatable, Sendable {
    case stopped
    case requestingPermission
    case running
    case denied
    case failed(String)
}

protocol CameraDriving {
    var session: AVCaptureSession { get }
    func start(deviceID: String, analyze: Bool)
    func stop()
    func setHandlers(snapshot: @escaping @MainActor @Sendable (FaceSnapshot) -> Void,
                     status: @escaping @MainActor @Sendable (CameraStatus) -> Void)
}

final class CameraEngine: NSObject, CameraDriving, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.macfaceai.camera.session")
    private let outputQueue = DispatchQueue(label: "com.macfaceai.camera.output")
    private let analyzer = FaceAnalyzer()
    private let callbackLock = NSLock()
    private var snapshotHandler: (@MainActor @Sendable (FaceSnapshot) -> Void)?
    private var statusHandler: (@MainActor @Sendable (CameraStatus) -> Void)?
    private var selectedID = ""
    private var configured = false
    private var wantsCapture = false
    private var askedPermission = false
    private var analyze = false
    private var nextFrame: UInt64 = 0
    private let logger = Logger(subsystem: "com.macfaceai.MacFaceAI", category: "camera")

    func setHandlers(
        snapshot: @escaping @MainActor @Sendable (FaceSnapshot) -> Void,
        status: @escaping @MainActor @Sendable (CameraStatus) -> Void
    ) {
        callbackLock.lock()
        snapshotHandler = snapshot
        statusHandler = status
        callbackLock.unlock()
    }

    override init() {
        super.init()
        for name in [AVCaptureSession.wasInterruptedNotification, AVCaptureSession.runtimeErrorNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(interrupted),
                                                   name: name, object: session)
        }
    }

    @objc private func interrupted(_ notification: Notification) {
        sessionQueue.async { [weak self] in
            guard let self, wantsCapture else { return }
            session.stopRunning()
            emit(status: .failed("Camera interrupted. Check your connection and retry."))
        }
    }

    func start(deviceID: String, analyze: Bool) {
        sessionQueue.async { [weak self] in
            self?.outputQueue.async { [weak self] in self?.analyze = analyze }
            self?.selectedID = deviceID
            self?.wantsCapture = true
            self?.startOnSessionQueue()
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.wantsCapture = false
            if self.configured {
                self.session.beginConfiguration()
                self.session.inputs.forEach(self.session.removeInput)
                self.session.outputs.forEach(self.session.removeOutput)
                self.session.commitConfiguration()
                self.configured = false
            }
            self.outputQueue.sync {}
            self.emit(status: .stopped)
        }
    }

    static func builtInCameraPresent() -> Bool {
        selectDevice() != nil
    }

    private func startOnSessionQueue() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            break
        case .notDetermined:
            guard !askedPermission else { return }
            askedPermission = true
            emit(status: .requestingPermission)
            let sessionQueue = self.sessionQueue
            AVCaptureDevice.requestAccess(for: .video) { [weak self, sessionQueue] granted in
                sessionQueue.async { [weak self] in
                    guard let self else { return }
                    self.askedPermission = false
                    guard self.wantsCapture else { return }
                    if granted {
                        self.startOnSessionQueue()
                    } else {
                        self.emit(status: .denied)
                    }
                }
            }
            return
        case .denied, .restricted:
            emit(status: .denied)
            return
        @unknown default:
            emit(status: .denied)
            return
        }

        if !configured {
            do {
                try configureSession()
                configured = true
            } catch {
                logger.error("Camera configuration failed: \(error.localizedDescription, privacy: .public)")
                emit(status: .failed(error.localizedDescription))
                return
            }
        }
        if !session.isRunning {
            session.startRunning()
        }
        emit(status: session.isRunning ? .running : .failed("The camera session did not start."))
    }

    private func configureSession() throws {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .high

        guard let device = selectedID.isEmpty ? Self.selectDevice() : Self.devices.first(where: { $0.uniqueID == selectedID }) else {
            throw MacFaceError.message("No camera was found. Connect a camera or use the built-in MacBook camera.")
        }
        let input = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(input) else {
            throw MacFaceError.message("This camera cannot be added to the capture session.")
        }
        session.addInput(input)

        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        output.setSampleBufferDelegate(self, queue: outputQueue)
        guard session.canAddOutput(output) else {
            session.removeInput(input)
            throw MacFaceError.message("Video output is not available for this camera.")
        }
        session.addOutput(output)

        if let connection = output.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(0) {
                connection.videoRotationAngle = 0
            }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = false
            }
        }

        do {
            try device.lockForConfiguration()
            let frameDuration = CMTime(value: 1, timescale: 15)
            if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameDuration <= frameDuration && frameDuration <= $0.maxFrameDuration }) {
                device.activeVideoMinFrameDuration = frameDuration
                device.activeVideoMaxFrameDuration = frameDuration
            }
            device.unlockForConfiguration()
        } catch {
            logger.error("Could not lock the camera frame rate: \(error.localizedDescription, privacy: .public)")
        }
    }

    static var devices: [AVCaptureDevice] {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .continuityCamera, .external],
            mediaType: .video,
            position: .unspecified
        )
        return discovery.devices
    }

    private static func selectDevice() -> AVCaptureDevice? {
        let available = devices
        if let builtInFront = available.first(where: { $0.deviceType == .builtInWideAngleCamera && $0.position == .front }) {
            return builtInFront
        }
        if let builtIn = available.first(where: { $0.deviceType == .builtInWideAngleCamera }) {
            return builtIn
        }
        return available.first
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        nextFrame += 1
        let snapshot = analyzer.analyze(pixelBuffer: pixelBuffer, frameID: nextFrame, embed: analyze)
        emit(snapshot: snapshot)
    }

    private func emit(snapshot: FaceSnapshot) {
        callbackLock.lock()
        let handler = snapshotHandler
        callbackLock.unlock()
        guard let handler else { return }
        DispatchQueue.main.async {
            handler(snapshot)
        }
    }

    private func emit(status: CameraStatus) {
        callbackLock.lock()
        let handler = statusHandler
        callbackLock.unlock()
        guard let handler else { return }
        DispatchQueue.main.async {
            handler(status)
        }
    }
}
