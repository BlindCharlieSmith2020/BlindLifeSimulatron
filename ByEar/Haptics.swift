import Foundation
import CoreHaptics
import UIKit
final class Haptics {
 static let shared = Haptics()
 private var engine: CHHapticEngine?
 var enabled = true
 var intensity: Float = 0.9
 func prepare() {
  guard CHHapticEngine.capabilitiesForHardware().supportsHaptics else { return }
  do { engine = try CHHapticEngine(); try engine?.start() } catch { engine = nil }
 }
 func tap(strength: Float = 1.0) { play(events: [(0, strength)], duration: 0.08) }
 /// Continuous bed created by AudioToHaptics from a sound slice:
 /// intensity from loudness, sharpness from brightness.
 func transformedBed(intensity: Float, sharpness: Float, duration: Double) {
  guard enabled else { return }
  guard let engine else { fallback(); return }
  let e = CHHapticEvent(eventType: .hapticContinuous,
   parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: max(0, min(1, intensity * self.intensity))),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: max(0, min(1, sharpness)))],
   relativeTime: 0, duration: duration)
  do { let player = try engine.makePlayer(with: CHHapticPattern(events: [e], parameters: [])); try player.start(atTime: CHHapticTimeImmediate) } catch { fallback() }
 }
 /// Transient tap created by AudioToHaptics from an onset in the sound.
 func transformedTap(intensity: Float, sharpness: Float) {
  guard enabled else { return }
  guard let engine else { fallback(); return }
  let e = CHHapticEvent(eventType: .hapticTransient,
   parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: max(0, min(1, intensity * self.intensity))),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: max(0, min(1, sharpness)))],
   relativeTime: 0)
  do { let player = try engine.makePlayer(with: CHHapticPattern(events: [e], parameters: [])); try player.start(atTime: CHHapticTimeImmediate) } catch { fallback() }
 }
 func doubleTick() { play(events: [(0, 0.9), (0.14, 0.9)], duration: 0.3) }
 func tripleTick() { play(events: [(0, 1), (0.11, 1), (0.22, 1)], duration: 0.4) }
 func swell(seconds: Double = 1.2, strength: Float = 0.7) {
  guard enabled, let engine else { fallback(); return }
  let p = CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1, strength * intensity))
  let s = CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.25)
  let e = CHHapticEvent(eventType: .hapticContinuous, parameters: [p, s], relativeTime: 0, duration: seconds)
  do { let player = try engine.makePlayer(with: CHHapticPattern(events: [e], parameters: [])); try player.start(atTime: CHHapticTimeImmediate) } catch { fallback() }
 }
 private func play(events: [(Double, Float)], duration: Double) {
  guard enabled else { return }
  guard let engine else { fallback(); return }
  let evs = events.map { t, v in
   CHHapticEvent(eventType: .hapticTransient,
    parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: min(1, v * intensity)),
                 CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.9)],
    relativeTime: t)
  }
  do { let player = try engine.makePlayer(with: CHHapticPattern(events: evs, parameters: [])); try player.start(atTime: CHHapticTimeImmediate) } catch { fallback() }
 }
 private func fallback() { UIImpactFeedbackGenerator(style: .heavy).impactOccurred(intensity: CGFloat(intensity)) }
}
