import CoreMedia
import QuartzCore
import CoreVideo
import Foundation
import Vision

struct FaceSnapshot: Sendable {
    var frameID: UInt64
    var time: TimeInterval
    var facesCount: Int
    var boundingBox: CGRect?
    var yaw: Float?
    var pitch: Float?
    var roll: Float?
    var quality: Float?
    var eyeOpenness: Float?
    var featurePrint: [Float]?
    var geometry: [Float]?
    var statusNote: String?

    var hasSingleFace: Bool { facesCount == 1 }

    var qualityWarning: String? {
        guard let box = boundingBox, box.width >= 0.12, abs(box.midX - 0.5) < 0.22,
              abs(box.midY - 0.5) < 0.25 else { return "Move closer and center your face." }
        guard let yaw, let roll, abs(yaw) < 0.24, abs(roll) < 0.25,
              abs(pitch ?? 0) < 0.35 else { return "Look straight at the camera." }
        guard let quality, quality >= 0.35 else { return "Poor image. Add light and hold still." }
        return nil
    }

    static func empty(frameID: UInt64, time: TimeInterval) -> FaceSnapshot {
        FaceSnapshot(
            frameID: frameID,
            time: time,
            facesCount: 0,
            boundingBox: nil,
            yaw: nil,
            pitch: nil,
            roll: nil,
            quality: nil,
            eyeOpenness: nil,
            featurePrint: nil,
            geometry: nil,
            statusNote: nil
        )
    }
}

final class FaceAnalyzer: @unchecked Sendable {
    private let provider: any EmbeddingProvider

    init(provider: any EmbeddingProvider = FaceEmbedder()) {
        self.provider = provider
    }

    private let processor = FaceImageProcessor()
    private var lastEmbeddingTime: TimeInterval = -.greatestFiniteMagnitude
    private let embeddingInterval: TimeInterval = 0.2

    func analyze(pixelBuffer: CVPixelBuffer, frameID: UInt64, embed: Bool) -> FaceSnapshot {
        let time = CACurrentMediaTime()
        var snapshot = FaceSnapshot.empty(frameID: frameID, time: time)
        do {
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            let detect = VNDetectFaceRectanglesRequest()
            detect.revision = VNDetectFaceRectanglesRequest.currentRevision
            try handler.perform([detect])
            let faces = detect.results ?? []
            snapshot.facesCount = faces.count
            guard let primary = largestFace(in: faces) else {
                snapshot.statusNote = "No face detected"
                return snapshot
            }
            if faces.count > 1 {
                snapshot.statusNote = "More than one face is in frame"
                return snapshot
            }
            snapshot.boundingBox = primary.boundingBox
            snapshot.yaw = floatNumber(primary.yaw)
            snapshot.pitch = floatNumber(primary.pitch)
            snapshot.roll = floatNumber(primary.roll)

            guard embed else { return snapshot }
            let landmarksRequest = VNDetectFaceLandmarksRequest()
            landmarksRequest.revision = VNDetectFaceLandmarksRequest.currentRevision
            if VNDetectFaceLandmarksRequest.revision(landmarksRequest.revision, supportsConstellation: .constellation76Points) {
                landmarksRequest.constellation = .constellation76Points
            } else {
                landmarksRequest.constellation = .constellation65Points
            }
            landmarksRequest.inputFaceObservations = [primary]
            try handler.perform([landmarksRequest])

            let qualityRequest = VNDetectFaceCaptureQualityRequest()
            qualityRequest.inputFaceObservations = [primary]
            try handler.perform([qualityRequest])
            if let quality = qualityRequest.results?.first?.faceCaptureQuality {
                snapshot.quality = quality
            }

            guard let landmarked = landmarksRequest.results?.first else {
                snapshot.statusNote = snapshot.statusNote ?? "Face landmarks were not available"
                return snapshot
            }
            let render = snapshot.qualityWarning == nil && time - lastEmbeddingTime >= embeddingInterval
            if let aligned = processor.alignedFace(pixelBuffer: pixelBuffer, observation: landmarked, render: render) {
                snapshot.geometry = aligned.geometry
                snapshot.eyeOpenness = aligned.eyeOpenness
                if let note = snapshot.qualityWarning {
                    snapshot.statusNote = note
                    return snapshot
                }
                if let image = aligned.image {
                    lastEmbeddingTime = time
                    snapshot.featurePrint = try provider.embed(image)
                }
            } else {
                snapshot.statusNote = snapshot.statusNote ?? "Keep both eyes visible so the face can be aligned"
            }
        } catch {
            snapshot.statusNote = "Face analysis failed: \(error.localizedDescription)"
        }
        return snapshot
    }

    private func largestFace(in faces: [VNFaceObservation]) -> VNFaceObservation? {
        faces.max { lhs, rhs in
            lhs.boundingBox.width * lhs.boundingBox.height < rhs.boundingBox.width * rhs.boundingBox.height
        }
    }

    private func floatNumber(_ number: NSNumber?) -> Float? {
        number.map { Float(truncating: $0) }
    }
}
