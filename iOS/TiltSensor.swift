import CoreMotion

/// How the phone is held, from its motion sensor. It runs only while the Mac is there to be told.
@MainActor
final class TiltSensor {
    private let motion = CMMotionManager()
    var onGravity: ((Double, Double, Double) -> Void)?     // in the phone's own axes, a few times a second
    var available: Bool { motion.isDeviceMotionAvailable }

    func set(running: Bool) {
        guard available, running != motion.isDeviceMotionActive else { return }
        guard running else { return motion.stopDeviceMotionUpdates() }
        motion.deviceMotionUpdateInterval = 0.25
        motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let gravity = data?.gravity else { return }
            let (x, y, z) = (gravity.x, gravity.y, gravity.z)
            MainActor.assumeIsolated { self?.onGravity?(x, y, z) }
        }
    }
}
