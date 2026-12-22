import Foundation
import ARKit
import AVFoundation

struct DepthGrid {
    var left: Float = 99, centre: Float = 99, right: Float = 99
    var headCentre: Float = 99, groundCentre: Float = 99
    func band(_ d: Float) -> String { d < 1 ? "near" : (d < 2.5 ? "mid" : "far") }
    var spoken: String { "Left \(band(left)), centre \(band(centre)), right \(band(right)). Head height \(band(headCentre)), ground \(band(groundCentre))." }
}

/// LiDAR depth to sound field. Wall = tone, gap = silence shaped like a door.
/// Glass reads as a gap. Simulator/awareness only, never navigation.
final class LiDARManager: NSObject, ObservableObject, ARSessionDelegate {
    @Published var grid = DepthGrid()
    @Published var running = false
    @Published var brightness: Float = 0
    var onCue: ((String) -> Void)?
    var audio: SceneAudio?
    private let session = ARSession()
    private var lastCue = Date.distantPast
    private var previousLeftGap = false, previousRightGap = false, previousCentreGap = false
    static var lidarAvailable: Bool {
        ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)
    }
    func start() {
        guard Self.lidarAvailable else {
            onCue?("LiDAR scene depth is not available on this device. Using camera brightness fallback tone only. Walls and gaps cannot be detected.")
            startBrightnessFallback()
            running = true
            return
        }
        let config = ARWorldTrackingConfiguration()
        config.frameSemantics = [.sceneDepth]
        session.delegate = self
        session.run(config, options: [.resetTracking, .removeExistingAnchors])
        running = true
        onCue?("LiDAR Room running. Point the phone forward. Wall is a tone, doorway is silence with a double tick. Glass can read as a gap. Check with your cane.")
    }
    func stop() {
        session.pause(); running = false
        captureSession?.stopRunning(); captureSession = nil
    }
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard let depth = frame.sceneDepth?.depthMap else { return }
        let g = Self.grid(from: depth)
        DispatchQueue.main.async {
            self.grid = g
            self.emitCues(g)
        }
    }
    static func grid(from map: CVPixelBuffer) -> DepthGrid {
        CVPixelBufferLockBaseAddress(map, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
        let w = CVPixelBufferGetWidth(map), h = CVPixelBufferGetHeight(map)
        guard let base = CVPixelBufferGetBaseAddress(map) else { return DepthGrid() }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(map)
        func sample(xFrac: Double, yFrac: Double) -> Float {
            let x = min(w - 1, max(0, Int(Double(w) * xFrac)))
            let y = min(h - 1, max(0, Int(Double(h) * yFrac)))
            let ptr = base.advanced(by: y * bytesPerRow + x * MemoryLayout<Float32>.size)
            return ptr.load(as: Float32.self)
        }
        func median(_ vals: [Float]) -> Float {
            let clean = vals.filter { $0.isFinite && $0 > 0.05 && $0 < 20 }.sorted()
            return clean.isEmpty ? 99 : clean[clean.count / 2]
        }
        func cell(x: Double, y: Double) -> Float {
            median([sample(xFrac: x, yFrac: y), sample(xFrac: x - 0.06, yFrac: y), sample(xFrac: x + 0.06, yFrac: y),
                    sample(xFrac: x, yFrac: y - 0.06), sample(xFrac: x, yFrac: y + 0.06)])
        }
        var g = DepthGrid()
        g.left = cell(x: 0.18, y: 0.5); g.centre = cell(x: 0.5, y: 0.5); g.right = cell(x: 0.82, y: 0.5)
        g.headCentre = cell(x: 0.5, y: 0.18); g.groundCentre = cell(x: 0.5, y: 0.85)
        return g
    }
    private func emitCues(_ g: DepthGrid) {
        guard Date().timeIntervalSince(lastCue) > 0.45 else { return }
        lastCue = Date()
        func wallTone(_ d: Float, pan: Float) {
            guard d < 3.5 else { return }
            let closeness = max(0, min(1, (3.5 - d) / 3.5))
            audio?.playTone(freq: 140 + Double(closeness) * 260, seconds: 0.4, pan: pan)
        }
        wallTone(g.left, pan: -0.85); wallTone(g.centre, pan: 0); wallTone(g.right, pan: 0.85)
        let leftGap = g.left > 2.5 && g.centre < 2.5
        let rightGap = g.right > 2.5 && g.centre < 2.5
        let centreGap = g.centre > 2.5 && (g.left < 2.5 || g.right < 2.5)
        if (leftGap && !previousLeftGap) || (rightGap && !previousRightGap) || (centreGap && !previousCentreGap) {
            // Gap double tick is a sound; AudioToHaptics turns it into touch.
            audio?.playTick()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { self.audio?.playTick() }
            let side = leftGap ? "left" : (rightGap ? "right" : "ahead")
            onCue?("Opening \(side), or glass. Check with your cane.")
        }
        previousLeftGap = leftGap; previousRightGap = rightGap; previousCentreGap = centreGap
        if g.centre < 1 { audio?.playTone(freq: 180, seconds: 0.2, pan: 0) }
        if g.headCentre < 1.2 && g.centre > 1.2 {
            audio?.playTone(freq: 1560, seconds: 0.18, pan: 0)
        }
        if g.groundCentre > 3 && g.centre < 2 {
            audio?.playTone(freq: 320, seconds: 0.35, pan: 0)
        }
    }
    // Camera brightness fallback (no LiDAR): tone pitch follows light level.
    private var captureSession: AVCaptureSession?
    private func startBrightnessFallback() {
        let session = AVCaptureSession()
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            onCue?("Camera unavailable too. LiDAR Room cannot run here.")
            return
        }
        session.addInput(input)
        let output = AVCaptureVideoDataOutput()
        output.setSampleBufferDelegate(self, queue: DispatchQueue(label: "byear.brightness"))
        if session.canAddOutput(output) { session.addOutput(output) }
        captureSession = session
        DispatchQueue.global(qos: .userInitiated).async { session.startRunning() }
    }
}
extension LiDARManager: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixel = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        CVPixelBufferLockBaseAddress(pixel, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        let w = CVPixelBufferGetWidth(pixel), h = CVPixelBufferGetHeight(pixel)
        guard let base = CVPixelBufferGetBaseAddress(pixel) else { return }
        let bpr = CVPixelBufferGetBytesPerRow(pixel)
        var sum = 0.0, count = 0
        for y in stride(from: 0, to: h, by: max(1, h / 24)) {
            for x in stride(from: 0, to: w, by: max(1, w / 24)) {
                sum += Double(base.load(fromByteOffset: y * bpr + x, as: UInt8.self)); count += 1
            }
        }
        let level = count > 0 ? Float(sum / Double(count) / 255.0) : 0
        DispatchQueue.main.async {
            self.brightness = level
            if Date().timeIntervalSince(self.lastCue) > 1.0 {
                self.lastCue = Date()
                self.audio?.playTone(freq: 220 + Double(level) * 440, seconds: 0.4, pan: 0)
            }
        }
    }
}
