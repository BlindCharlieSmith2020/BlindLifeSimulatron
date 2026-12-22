import Foundation
import AVFoundation
import CoreHaptics
import GameController

/// One analysed slice of sound. Every generated scene event, loop window,
/// Learn-sound, LiDAR cue and optional microphone window becomes one of
/// these before it is felt. Nothing reaches the haptic engine by a separate
/// hand-coded shortcut any more.
struct SoundSlice {
    var name: String
    var loudness: Float          // RMS, 0...1-ish
    var peak: Float
    var low: Float               // rumble / body
    var mid: Float               // voice / traffic body
    var high: Float              // hiss / ticks / brightness
    var transient: Float         // onset strength, peak compared with RMS
    var balance: Float           // -1 left, 0 centre, +1 right
    var duration: Double
    var azimuth: Float = 0       // degrees, -90 left ... +90 right
    var elevation: Float = 0     // degrees, negative below, positive above
    var distance: Float = 1      // metres, modelled
    var occlusion: Float = 0     // 0 clear ... 1 behind a wall

    var brightness: Float {
        let total = max(0.0001, low + mid + high)
        return max(0, min(1, (mid * 0.45 + high) / total))
    }
    var spoken: String {
        let side = balance < -0.25 ? "left" : (balance > 0.25 ? "right" : "centre")
        return "\(name): loudness \(Int(min(1, loudness) * 100)) percent, low \(Int(min(1, low) * 100)), mid \(Int(min(1, mid) * 100)), high \(Int(min(1, high) * 100)), transient \(Int(min(1, transient) * 100)), \(side), modelled distance \(String(format: "%.1f", distance)) metres."
    }
}

enum HapticSpectrum: String, CaseIterable, Identifiable {
    case full = "Full spectrum"
    case lowOnly = "Low sounds only"
    var id: String { rawValue }
}

/// Transforms sound itself into touch.
///
/// Mapping, plainly:
/// - loudness        -> haptic intensity
/// - brightness      -> haptic sharpness (bright tick = crisp, rumble = soft)
/// - transient/onset -> a haptic transient tap on top of the continuous bed
/// - rhythm          -> repeated onsets become repeated taps
/// - low band        -> the continuous rolling bed you feel in your hand
/// - stereo balance  -> iPhone has ONE haptic actuator, so left/right cannot
///   literally move across the phone. Balance instead changes the pattern:
///   left sounds feel rounder and slightly softer, right sounds crisper,
///   centre sounds fullest. With a DualSense, balance really does move
///   between the left and right handle motors.
final class AudioToHaptics: ObservableObject {
    static let shared = AudioToHaptics()

    @Published var lastSlice: SoundSlice?
    @Published var slicesTransformed = 0

    var enabled = true
    var strength: Float = 0.9
    var sensitivity: Float = 1.0
    var spectrum: HapticSpectrum = .full
    var microphoneToHaptics = false

    private var lastFelt = Date.distantPast
    private var previousLoudness: Float = 0

    // MARK: Analysis

    /// Analyse a generated stereo buffer in one window. Bands are estimated
    /// with one-pole filters: low = heavily smoothed signal, high = signal
    /// minus smoothed signal, mid = what is left between. Honest, cheap,
    /// real-time, and good enough to feel traffic differently from rain.
    func analyse(buffer: AVAudioPCMBuffer, name: String,
                 azimuth: Float = 0, elevation: Float = 0,
                 distance: Float = 1, occlusion: Float = 0) -> SoundSlice? {
        guard let ch = buffer.floatChannelData, buffer.frameLength > 0 else { return nil }
        let n = Int(buffer.frameLength)
        let channels = Int(buffer.format.channelCount)
        var sumSq: Float = 0, peak: Float = 0
        var leftSq: Float = 0, rightSq: Float = 0
        var lowState: Float = 0, midState: Float = 0
        var lowSq: Float = 0, midSq: Float = 0, highSq: Float = 0
        // Step through at most ~8192 samples so analysis never stalls audio.
        let step = max(1, n / 8192)
        var counted = 0
        var i = 0
        while i < n {
            let l = ch[0][i]
            let r = channels > 1 ? ch[1][i] : l
            let mono = (l + r) * 0.5
            sumSq += mono * mono
            peak = max(peak, abs(mono))
            leftSq += l * l
            rightSq += r * r
            lowState += 0.02 * (mono - lowState)          // deep rumble
            midState += 0.25 * (mono - midState)          // body
            let low = lowState
            let mid = midState - lowState
            let high = mono - midState
            lowSq += low * low; midSq += mid * mid; highSq += high * high
            counted += 1
            i += step
        }
        guard counted > 0 else { return nil }
        let c = Float(counted)
        let rms = sqrt(sumSq / c)
        let left = sqrt(leftSq / c), right = sqrt(rightSq / c)
        let balance: Float = (left + right) > 0.0001 ? (right - left) / (right + left) : 0
        let onset = max(0, rms - previousLoudness)
        previousLoudness = rms
        let transient = max(0, min(1, (peak - rms) * 2.2 + onset * 3.0))
        return SoundSlice(
            name: name,
            loudness: min(1, rms * 2.4),
            peak: min(1, peak),
            low: min(1, sqrt(lowSq / c) * 3.2),
            mid: min(1, sqrt(midSq / c) * 3.2),
            high: min(1, sqrt(highSq / c) * 3.2),
            transient: transient,
            balance: max(-1, min(1, balance)),
            duration: Double(buffer.frameLength) / buffer.format.sampleRate,
            azimuth: azimuth, elevation: elevation,
            distance: distance, occlusion: occlusion)
    }

    /// Analyse then feel a buffer. This is the single doorway every sound
    /// event in Blind Life Simulatron passes through.
    func feel(buffer: AVAudioPCMBuffer, name: String,
              azimuth: Float = 0, elevation: Float = 0,
              distance: Float = 1, occlusion: Float = 0) {
        guard let slice = analyse(buffer: buffer, name: name, azimuth: azimuth,
                                  elevation: elevation, distance: distance,
                                  occlusion: occlusion) else { return }
        feel(slice: slice)
    }

    func feel(slice: SoundSlice) {
        DispatchQueue.main.async {
            self.lastSlice = slice
            self.slicesTransformed += 1
        }
        guard enabled else { return }
        // Throttle pattern creation; rhythm still reads at ~6 slices/second,
        // and strong transients always break through immediately.
        let now = Date()
        if now.timeIntervalSince(lastFelt) < 0.16 && slice.transient < 0.55 { return }
        lastFelt = now

        let gated: Float
        switch spectrum {
        case .full: gated = slice.loudness
        case .lowOnly: gated = max(slice.low, slice.loudness * 0.35)
        }
        let distanceGain = Float(1.0 / max(0.35, Double(slice.distance)))
        let occlusionGain = 1 - slice.occlusion * 0.55
        var intensity = gated * strength * sensitivity * distanceGain * occlusionGain
        // Centre sounds feel fullest on the single iPhone actuator;
        // side sounds step back slightly and change character instead.
        intensity *= 1 - abs(slice.balance) * 0.22
        intensity = max(0, min(1, intensity))
        guard intensity > 0.03 || slice.transient > 0.5 else { return }

        var sharpness = spectrum == .lowOnly ? 0.12 : 0.15 + slice.brightness * 0.8
        // Left = rounder, right = crisper: the honest single-actuator
        // translation of stereo position.
        sharpness += slice.balance * 0.18
        sharpness = max(0.02, min(1, sharpness))

        let bedDuration = max(0.12, min(1.4, slice.duration))
        Haptics.shared.transformedBed(intensity: intensity, sharpness: sharpness,
                                      duration: bedDuration)
        if slice.transient > 0.38 {
            let tapIntensity = max(0, min(1, slice.transient * strength * sensitivity))
            Haptics.shared.transformedTap(intensity: tapIntensity,
                                          sharpness: max(sharpness, 0.55))
        }
        feelOnDualSense(slice: slice, intensity: intensity, sharpness: sharpness)
    }

    /// DualSense really has two sides, so balance becomes left/right motor
    /// strength there. Optional, never required.
    private func feelOnDualSense(slice: SoundSlice, intensity: Float, sharpness: Float) {
        guard let controller = GCController.controllers().first,
              let haptics = controller.haptics else { return }
        let leftGain = max(0, min(1, 0.5 - slice.balance * 0.5))
        let rightGain = max(0, min(1, 0.5 + slice.balance * 0.5))
        for (locality, gain) in [(GCHapticsLocality.leftHandle, leftGain),
                                 (GCHapticsLocality.rightHandle, rightGain)] where gain > 0.08 {
            guard let engine = haptics.createEngine(withLocality: locality) else { continue }
            do {
                try engine.start()
                let event = CHHapticEvent(
                    eventType: .hapticContinuous,
                    parameters: [
                        CHHapticEventParameter(parameterID: .hapticIntensity,
                                               value: max(0, min(1, intensity * gain * 1.6))),
                        CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness)
                    ],
                    relativeTime: 0, duration: max(0.12, min(0.8, slice.duration)))
                let player = try engine.makePlayer(with: CHHapticPattern(events: [event], parameters: []))
                try player.start(atTime: CHHapticTimeImmediate)
            } catch {
                // Controller haptics are a bonus; iPhone haptics already played.
            }
        }
    }

    var diagnostics: String {
        let last = lastSlice?.spoken ?? "nothing yet"
        return "Sound-to-haptics \(enabled ? "on" : "off"), strength \(Int(strength * 100)) percent, sensitivity \(Int(sensitivity * 100)) percent, \(spectrum.rawValue.lowercased()), microphone to haptics \(microphoneToHaptics ? "on" : "off"). \(slicesTransformed) sound slices transformed. Last slice: \(last) iPhone has one haptic actuator, so left and right change the feel rather than the place; a DualSense moves it between handles."
    }
}
