import Testing
import Foundation
import AVFoundation
@testable import MacFaceCore

private final class FakeCamera: CameraDriving {
    let session = AVCaptureSession()
    var starts = 0
    var stops = 0
    var frame: (@MainActor @Sendable (FaceSnapshot) -> Void)?
    var state: (@MainActor @Sendable (CameraStatus) -> Void)?
    func setHandlers(snapshot: @escaping @MainActor @Sendable (FaceSnapshot) -> Void,
                     status: @escaping @MainActor @Sendable (CameraStatus) -> Void) {
        frame = snapshot
        state = status
    }
    func start(deviceID: String, analyze: Bool) { starts += 1 }
    func stop() { stops += 1 }
}

@Test @MainActor func cameraRecoveryAndCancellation() {
    let fake = FakeCamera()
    let camera = CameraService(engine: fake)
    for error in [CameraStatus.denied, .failed("No camera"), .failed("Interrupted")] {
        camera.acquire()
        fake.state?(.requestingPermission)
        fake.state?(error)
        #expect(camera.status == error)
        camera.release()
        camera.acquire()
        fake.state?(.running)
        fake.frame?(.empty(frameID: 1, time: 1))
        #expect(camera.snapshot?.facesCount == 0)
        camera.release()
        fake.frame?(.empty(frameID: 2, time: 2))
        #expect(camera.status == .stopped && camera.snapshot == nil)
    }
    #expect(fake.starts == 6 && fake.stops == 6)
}

@Test func qualityAndFaceCount() {
    var face = FaceSnapshot.empty(frameID: 0, time: 0)
    face.boundingBox = CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4)
    face.yaw = 0
    face.roll = 0
    face.quality = 0.12
    face.facesCount = 1
    #expect(face.qualityWarning?.contains("light") == true)
    face.quality = 0.7
    #expect(face.qualityWarning == nil)
    for count in [0, 2] {
        face.facesCount = count
        #expect(!face.hasSingleFace)
    }
}

@Test func movementSequence() {
    var detector = LivenessDetector()
    var time = 0.0
    func step(_ yaw: Float = 0, eyes: Float = 0.3, present: Bool = true) -> LivenessPhase {
        time += 0.125
        return detector.ingest(PoseSample(time: time, facePresent: present,
            box: CGRect(x: 0.3, y: 0.3, width: 0.4, height: 0.4),
            yaw: yaw, pitch: 0, roll: 0, eyeOpenness: eyes))
    }
    for _ in 0..<12 { _ = step() }
    #expect(detector.phase == .blink)
    _ = step(eyes: 0.08)
    #expect(step() == .turnOneSide)
    for yaw: Float in [0.1, 0.2, 0.35, 0.1, -0.1, -0.35] { _ = step(yaw) }
    #expect(detector.phase == .passed)
    #expect(step(present: false).isTerminalFailure)
    detector.reset()
    _ = step()
    time += 31
    #expect(step().isTerminalFailure)
}

private func profile() -> FaceProfile {
    let sample = EnrollmentSample(featurePrint: [3, 4], geometry: [1, 0], quality: 0.8,
                                  capturedAt: Date(), alignmentVersion: 2)
    return FaceProfile(id: UUID(), displayName: "Fixture", createdAt: Date(), updatedAt: Date(),
                       samples: Array(repeating: sample, count: 6))
}

@Test func thresholdAndAmbiguity() {
    let probe = ProbeEmbedding(featurePrint: [1, 0], geometry: [1, 0])
    let edge = Double(Similarity.cosine([1, 0], [3, 4]))
    #expect(MatchPolicy.decide(probe: probe, profiles: [profile()], threshold: edge).accepted)
    #expect(!MatchPolicy.decide(probe: probe, profiles: [profile()], threshold: edge.nextUp).accepted)
    #expect(!MatchPolicy.decide(probe: probe, profiles: [profile(), profile()], threshold: 0.5).accepted)
    var old = profile()
    old.samples[0].alignmentVersion = nil
    #expect(!MatchPolicy.decide(probe: probe, profiles: [old], threshold: 0.5).accepted)
}

@Test func sealedStorageAcrossLaunches() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: url) }
    let key = TemplateCrypto.makeKey()
    let store = EncryptedTemplateStore(fileURL: url, key: key)
    let database = TemplateDatabase(version: 1, featurePrintRevision: 2, profiles: [profile()])
    try store.save(database)
    for _ in 0..<3 {
        let reopened = EncryptedTemplateStore(fileURL: url, key: key)
        #expect(try reopened.load(featurePrintRevision: 2) == database)
    }
    var bytes = try Data(contentsOf: url)
    #expect(bytes.range(of: Data("Fixture".utf8)) == nil)
    bytes[0] ^= 1
    try bytes.write(to: url)
    #expect(throws: (any Error).self) { try store.load(featurePrintRevision: 2) }
    try store.deleteFile()
    #expect(!FileManager.default.fileExists(atPath: url.path))
}

@Test func sessionExpiry() {
    let start = ContinuousClock.now
    let session = DemoSession(seconds: 30, now: start)
    #expect(session.valid(at: start))
    #expect(!session.valid(at: start.advanced(by: .seconds(30))))
}

@Test func unavailableTouchID() {
    #expect(!BiometricAuthService.supportsTouchID(canEvaluate: false, type: .touchID))
    #expect(!BiometricAuthService.supportsTouchID(canEvaluate: true, type: .none))
}

@Test func syntheticMatcherBenchmark() {
    var fixture = profile()
    let vector = (0..<768).map { Float($0 % 17) / 17 }
    for i in fixture.samples.indices { fixture.samples[i].featurePrint = vector }
    let probe = ProbeEmbedding(featurePrint: vector, geometry: [1, 0])
    var hits = 0
    let elapsed = ContinuousClock().measure {
        for _ in 0..<1000 {
            if MatchPolicy.decide(probe: probe, profiles: [fixture], threshold: 0.8).accepted {
                hits += 1
            }
        }
    }
    #expect(hits == 1000)
    print("Benchmark 1000 matches: \(elapsed)")
}

@Test func pausedProfileAndConfirmation() throws {
    var face = profile()
    face.paused = true
    let decoded = try JSONDecoder().decode(FaceProfile.self, from: JSONEncoder().encode(face))
    let probe = ProbeEmbedding(featurePrint: [3, 4], geometry: [1, 0])
    #expect(!MatchPolicy.decide(probe: probe, profiles: [decoded], threshold: 0.8).accepted)
    face.paused = false
    #expect(MatchPolicy.decide(probe: probe, profiles: [face], threshold: 0.8).accepted)
    var run = MatchConfirmation()
    let results = [run.accept(face.id, at: 0), run.accept(face.id, at: 0),
                   run.accept(UUID(), at: 0.2), run.accept(face.id, at: 0.4),
                   run.accept(face.id, at: 2), run.accept(face.id, at: 2.2),
                   run.accept(face.id, at: 2.4)]
    #expect(results == [false, false, false, false, false, false, true])
}
