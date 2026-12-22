import Foundation
import AVFoundation

/// A modelled sound source in the space around Charlie.
/// Azimuth: -90 hard left, 0 ahead, +90 hard right.
/// Elevation: negative below ear level, positive above.
/// Distance in metres. Occlusion: 0 clear air, 1 behind a solid wall.
struct SoundSource {
    var azimuth: Float
    var elevation: Float
    var distance: Float
    var occlusion: Float = 0

    /// Inverse-square-ish loudness: twice as far, roughly a quarter as loud,
    /// softened so near sounds never explode.
    var gain: Float {
        let d = max(0.4, distance)
        return Float(1.0 / (1.0 + Double(d * d) * 0.28)) * (1 - occlusion * 0.6)
    }
    /// Equal-power stereo pan from azimuth, rotated by head orientation.
    func pan(headAzimuth: Float) -> Float {
        let relative = azimuth - headAzimuth
        return max(-1, min(1, sin(relative * .pi / 180)))
    }
    /// Air absorbs high frequencies with distance; walls absorb far more.
    /// Returns 0 (muffled) ... 1 (bright and close).
    var brightness: Float {
        let air = exp(-Double(distance) * 0.10)
        return Float(max(0.05, min(1, air))) * (1 - occlusion * 0.8)
    }
    /// Doppler factor for a source moving toward/away, metres per second.
    /// Positive speed = approaching = pitch rises.
    func doppler(approachSpeed: Float) -> Double {
        let speedOfSound = 343.0
        return speedOfSound / max(60.0, speedOfSound - Double(approachSpeed))
    }
}

/// The acoustic character of a place: how big it feels, how long echoes
/// live, how bright the air is. Applied with AVAudioUnitReverb + EQ in the
/// engine graph and with early-reflection taps baked into generated loops.
struct AcousticPreset {
    var name: String
    var reverbPreset: AVAudioUnitReverbPreset
    var wetDryMix: Float        // percent
    var earlyReflectionMs: Double
    var reflectionGain: Float
    var lowpassHz: Float        // air/occlusion brightness ceiling
    var spoken: String

    static func forScene(_ scene: SceneID) -> AcousticPreset {
        switch scene {
        case .street:
            return AcousticPreset(name: "Open street", reverbPreset: .largeHall,
                wetDryMix: 14, earlyReflectionMs: 38, reflectionGain: 0.20,
                lowpassHz: 12000,
                spoken: "Open street: buildings throw one clear reflection back, traffic passes with Doppler pitch fall, distant sounds lose their top end.")
        case .supermarket:
            return AcousticPreset(name: "Supermarket hall", reverbPreset: .largeRoom,
                wetDryMix: 26, earlyReflectionMs: 24, reflectionGain: 0.32,
                lowpassHz: 10000,
                spoken: "Supermarket hall: hard floors and freezer cabinets, short bright reflections, scanner beeps bouncing off shelves.")
        case .rain:
            return AcousticPreset(name: "Rain outdoors", reverbPreset: .cathedral,
                wetDryMix: 8, earlyReflectionMs: 55, reflectionGain: 0.12,
                lowpassHz: 9000,
                spoken: "Rain outdoors: almost no room echo, sound soaked and softened, drips close and bright against distant washed traffic.")
        case .house:
            return AcousticPreset(name: "Quiet house", reverbPreset: .smallRoom,
                wetDryMix: 18, earlyReflectionMs: 11, reflectionGain: 0.26,
                lowpassHz: 8000,
                spoken: "Quiet house: small-room reflections, fridge hum through a doorway slightly muffled, clock close and dry.")
        case .cane:
            return AcousticPreset(name: "Footpath and park", reverbPreset: .mediumHall,
                wetDryMix: 12, earlyReflectionMs: 30, reflectionGain: 0.16,
                lowpassHz: 13000,
                spoken: "Footpath and park: open air, cane taps sharp on concrete, birds high and distant, traffic behind a hedge muffled.")
        case .dream:
            return AcousticPreset(name: "Dream space", reverbPreset: .cathedral,
                wetDryMix: 55, earlyReflectionMs: 140, reflectionGain: 0.45,
                lowpassHz: 7000,
                spoken: "Dream space: long slow echoes, sounds arriving from everywhere and nowhere, deliberately unreal.")
        case .lidar:
            return AcousticPreset(name: "Room awareness", reverbPreset: .smallRoom,
                wetDryMix: 10, earlyReflectionMs: 9, reflectionGain: 0.18,
                lowpassHz: 11000,
                spoken: "Room awareness: close, dry and honest, so wall tones and gap silence stay easy to tell apart.")
        }
    }
}
