import Foundation
import CoreMotion
final class MotionManager: ObservableObject {
    @Published var tilt: Float = 0.5
    @Published var pan: Float = 0
    @Published var headphoneMotionAvailable = false
    private let motion = CMMotionManager()
    private let headphones = CMHeadphoneMotionManager()
    var onUpdate: ((Float, Float) -> Void)?
    /// Head orientation in degrees for the spatial sound world.
    var onHeadOrientation: ((Float, Float) -> Void)?
    func start() {
        headphoneMotionAvailable = headphones.isDeviceMotionAvailable
        if headphones.isDeviceMotionAvailable {
            headphones.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let self, let a = data?.attitude else { return }
                self.pan = Float(max(-1, min(1, a.yaw / 1.2)))
                self.onUpdate?(self.tilt, self.pan)
                self.onHeadOrientation?(Float(a.yaw * 180 / .pi), Float(a.pitch * 180 / .pi))
            }
        }
        if motion.isDeviceMotionAvailable {
            motion.deviceMotionUpdateInterval = 0.1
            motion.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
                guard let self, let a = data?.attitude else { return }
                self.tilt = Float(max(0, min(1, 0.5 + a.pitch / 1.4)))
                if !self.headphones.isDeviceMotionAvailable {
                    self.pan = Float(max(-1, min(1, a.roll / 1.2)))
                }
                self.onUpdate?(self.tilt, self.pan)
                if !self.headphones.isDeviceMotionAvailable {
                    self.onHeadOrientation?(Float(a.roll * 180 / .pi), Float(a.pitch * 180 / .pi))
                }
            }
        }
    }
    func stop() { motion.stopDeviceMotionUpdates(); headphones.stopDeviceMotionUpdates() }
    var diagnostics: String {
        "Device motion: \(motion.isDeviceMotionAvailable ? "available" : "not available"). Headphone motion: \(headphones.isDeviceMotionAvailable ? "available" : "not available, stereo pan fallback")."
    }
}
