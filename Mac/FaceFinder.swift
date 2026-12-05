import Foundation
import Vision

/// Finds the face in the iPhone's preview picture. It all happens on this Mac, and nothing is kept.
final class FaceFinder: @unchecked Sendable {
    private let queue = DispatchQueue(label: "clapless.face", qos: .utility)
    private let lock = NSLock()
    private var busy = false

    /// False, and nothing happens, while the last picture is still being looked at.
    @discardableResult
    func find(in jpeg: Data, then: @escaping @MainActor (FaceReading?) -> Void) -> Bool {
        let free = lock.withLock { () -> Bool in
            if busy { return false }
            busy = true
            return true
        }
        guard free else { return false }
        queue.async { [self] in
            let found = Self.look(at: jpeg)
            DispatchQueue.main.async { [self] in
                lock.withLock { busy = false }
                MainActor.assumeIsolated { then(found) }
            }
        }
        return true
    }

    static func look(at jpeg: Data) -> FaceReading? {
        let request = VNDetectFaceLandmarksRequest()
        guard (try? VNImageRequestHandler(data: jpeg).perform([request])) != nil,
              let faces = request.results, let index = FaceReading.largest(faces.map(\.boundingBox)) else { return nil }
        return FaceReading(visionBox: faces[index].boundingBox, eyes: eyes(of: faces[index]))
    }

    /// The point between the eyes, in the picture's coordinates. Vision gives them within the face box.
    private static func eyes(of face: VNFaceObservation) -> CGPoint? {
        guard let left = centre(face.landmarks?.leftEye), let right = centre(face.landmarks?.rightEye) else { return nil }
        let box = face.boundingBox
        return CGPoint(x: box.minX + (left.x + right.x) / 2 * box.width,
                       y: box.minY + (left.y + right.y) / 2 * box.height)
    }

    private static func centre(_ region: VNFaceLandmarkRegion2D?) -> CGPoint? {
        guard let points = region?.normalizedPoints, !points.isEmpty else { return nil }
        let sum = points.reduce(CGPoint.zero) { CGPoint(x: $0.x + $1.x, y: $0.y + $1.y) }
        return CGPoint(x: sum.x / CGFloat(points.count), y: sum.y / CGFloat(points.count))
    }
}
