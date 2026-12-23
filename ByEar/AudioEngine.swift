import Foundation
import AVFoundation

/// Safe spatial audio: engine is created lazily, a complete silent anchor
/// graph is connected before start, and every generated buffer exactly
/// matches the engine output format (sample rate, channels, common format,
/// interleaving). If anything fails, a plain AVAudioPlayer loop takes over
/// and the failure is spoken, never a crash. Lessons from Parallel Blindness.
final class SceneAudio: ObservableObject {
    @Published var isPlaying = false
    @Published var currentScene: SceneID?
    @Published var micLevel: Float = 0
    var volume: Float = 0.85
    var micEnabled = false
    var onEvent: ((String) -> Void)?

    private var engine: AVAudioEngine?
    private var format: AVAudioFormat?
    private var loopPlayer: AVAudioPlayerNode?
    private var eventPlayer: AVAudioPlayerNode?
    private var sampler: AVAudioUnitSampler?
    private var fallbackPlayer: AVAudioPlayer?
    private var eventTimer: Timer?
    private var tickCount = 0
    private var panOffset: Float = 0
    private var tiltBrightness: Float = 0.5
    private var headAzimuth: Float = 0     // degrees, from headphone motion
    private var headElevation: Float = 0
    private var eq: AVAudioUnitEQ?
    private var reverb: AVAudioUnitReverb?
    private var loopBuffer: AVAudioPCMBuffer?
    private var loopWindowTimer: Timer?
    private var loopWindowIndex = 0
    var currentPreset: AcousticPreset?

    func setPanOffset(_ v: Float) {
        panOffset = max(-1, min(1, v))
        loopPlayer?.pan = panOffset * 0.7
    }
    func setTilt(_ v: Float) {
        tiltBrightness = max(0, min(1, v))
        loopPlayer?.volume = volume * (0.55 + 0.45 * tiltBrightness)
    }
    /// Head-tracked orientation: turning your head rotates the sound world
    /// the other way, and looking up/down changes brightness, as in life.
    func setHeadOrientation(azimuthDegrees: Float, elevationDegrees: Float) {
        headAzimuth = max(-90, min(90, azimuthDegrees))
        headElevation = max(-60, min(60, elevationDegrees))
        setPanOffset(-sin(headAzimuth * .pi / 180))
        if let eq, eq.bands.count > 0 {
            let base = currentPreset?.lowpassHz ?? 11000
            eq.bands[0].frequency = max(800, min(16000, base * (0.75 + headElevation / 120)))
        }
    }

    private func configureSession() {
        let s = AVAudioSession.sharedInstance()
        do {
            if micEnabled {
                try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .allowBluetoothA2DP, .defaultToSpeaker])
            } else {
                try s.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try s.setActive(true)
        } catch {
            onEvent?("Audio session problem: \(error.localizedDescription). Trying playback anyway.")
        }
    }

    func play(scene: SceneID) {
        stop(announce: false)
        configureSession()
        currentScene = scene
        do {
            try startEngine(scene: scene)
            isPlaying = true
        } catch {
            onEvent?("Spatial engine unavailable: \(error.localizedDescription). Using plain stereo fallback player.")
            startFallback(scene: scene)
            isPlaying = fallbackPlayer != nil
        }
        startEvents(scene: scene)
    }

    private func startEngine(scene: SceneID) throws {
        let eng = AVAudioEngine()
        let outFormat = eng.outputNode.outputFormat(forBus: 0)
        guard outFormat.sampleRate > 0, outFormat.channelCount > 0 else {
            throw NSError(domain: "ByEar", code: 1, userInfo: [NSLocalizedDescriptionKey: "No audio output format available"])
        }
        let channels = min(outFormat.channelCount, 2)
        guard let fmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: outFormat.sampleRate, channels: channels, interleaved: false) else {
            throw NSError(domain: "ByEar", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not create matching audio format"])
        }
        format = fmt
        let mixer = eng.mainMixerNode
        // Complete graph BEFORE start: silent anchor, loop player, event player, sampler.
        let anchor = AVAudioPlayerNode()
        let loop = AVAudioPlayerNode()
        let event = AVAudioPlayerNode()
        let samp = AVAudioUnitSampler()
        // Lifelike space: every scene/event sound passes through an
        // air-absorption lowpass EQ and the room's reverb before the mixer.
        let eqUnit = AVAudioUnitEQ(numberOfBands: 1)
        eqUnit.bands[0].filterType = .lowPass
        eqUnit.bands[0].frequency = 11000
        eqUnit.bands[0].bypass = false
        let reverbUnit = AVAudioUnitReverb()
        let preset = AcousticPreset.forScene(scene)
        currentPreset = preset
        reverbUnit.loadFactoryPreset(preset.reverbPreset)
        reverbUnit.wetDryMix = preset.wetDryMix
        eqUnit.bands[0].frequency = preset.lowpassHz
        // Each player gets its OWN EQ/reverb chain. Connecting two players
        // to one single-input EQ disconnects the first player, which made
        // loop.play() throw "player started when in a disconnected state".
        let eventEQ = AVAudioUnitEQ(numberOfBands: 1)
        eventEQ.bands[0].filterType = .lowPass
        eventEQ.bands[0].frequency = preset.lowpassHz
        eventEQ.bands[0].bypass = false
        let eventReverb = AVAudioUnitReverb()
        eventReverb.loadFactoryPreset(preset.reverbPreset)
        eventReverb.wetDryMix = preset.wetDryMix
        eng.attach(anchor); eng.attach(loop); eng.attach(event); eng.attach(samp)
        eng.attach(eqUnit); eng.attach(reverbUnit); eng.attach(eventEQ); eng.attach(eventReverb)
        eng.connect(anchor, to: mixer, format: fmt)
        eng.connect(loop, to: eqUnit, format: fmt)
        eng.connect(eqUnit, to: reverbUnit, format: fmt)
        eng.connect(reverbUnit, to: mixer, format: fmt)
        eng.connect(event, to: eventEQ, format: fmt)
        eng.connect(eventEQ, to: eventReverb, format: fmt)
        eng.connect(eventReverb, to: mixer, format: fmt)
        eng.connect(samp, to: mixer, format: nil)
        eq = eqUnit; reverb = reverbUnit
        mixer.outputVolume = volume
        eng.prepare()
        try eng.start()
        engine = eng; loopPlayer = loop; eventPlayer = event; sampler = samp
        if let silent = makeBuffer(seconds: 0.25, recipe: .silence) {
            anchor.scheduleBuffer(silent, at: nil, options: [.loops], completionHandler: nil)
            anchor.play()
        }
        guard let buf = makeBuffer(seconds: 6, recipe: .scene(scene)) else {
            throw NSError(domain: "ByEar", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not generate scene sound"])
        }
        loopBuffer = buf
        loop.scheduleBuffer(buf, at: nil, options: [.loops], completionHandler: nil)
        loop.volume = volume
        loop.pan = panOffset * 0.7
        loop.play()
        startLoopHapticWindows(scene: scene)
        if micEnabled { installMicTap(engine: eng) }
    }

    private func installMicTap(engine eng: AVAudioEngine) {
        let input = eng.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            onEvent?("Microphone input unavailable. Scene continues without the microphone layer.")
            return
        }
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
            guard let self, let ch = buffer.floatChannelData else { return }
            let n = Int(buffer.frameLength)
            guard n > 0 else { return }
            var sum: Float = 0
            for i in 0..<n { let v = ch[0][i]; sum += v * v }
            let rms = sqrt(sum / Float(n))
            // Optional: your real room, transformed into touch as well.
            if AudioToHaptics.shared.microphoneToHaptics {
                AudioToHaptics.shared.feel(buffer: buffer, name: "Your real surroundings")
            }
            DispatchQueue.main.async {
                self.micLevel = rms
                // Reactive layer: real room swells gently under the scene. No ducking of speech.
                self.loopPlayer?.volume = self.volume * (0.75 + min(0.45, rms * 6))
            }
        }
    }

    enum Recipe { case silence; case scene(SceneID); case tone(freq: Double, seconds: Double, pan: Float); case tick }

    func makeBuffer(seconds: Double, recipe: Recipe) -> AVAudioPCMBuffer? {
        guard let fmt = format else { return nil }
        let frames = AVAudioFrameCount(fmt.sampleRate * seconds)
        guard frames > 0, let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames), let ch = buf.floatChannelData else { return nil }
        buf.frameLength = frames
        let sr = fmt.sampleRate
        var seed: UInt64 = 88172645463325252
        func noise() -> Float { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Float(Int64(bitPattern: seed % 2000000)) / 1000000.0 - 1.0 }
        var lp: Float = 0
        for i in 0..<Int(frames) {
            let t = Double(i) / sr
            var l: Float = 0, r: Float = 0
            switch recipe {
            case .silence:
                break
            case .tick:
                let env = Float(exp(-t * 60))
                l = sin(Float(2 * Double.pi * 1800 * t)) * env * 0.5; r = l
            case .tone(let freq, _, let pan):
                let env = Float(min(1, t * 20) * min(1, (seconds - t) * 20))
                let v = sin(Float(2 * Double.pi * freq * t)) * env * 0.35
                l = v * (1 - max(0, pan)); r = v * (1 + min(0, pan))
            case .scene(let scene):
                let n = noise(); lp += 0.08 * (n - lp)
                switch scene {
                case .street:
                    let swell = Float(0.5 + 0.5 * sin(2 * Double.pi * t / 6))
                    let pan = Float(sin(2 * Double.pi * t / 6))
                    let v = lp * (0.25 + 0.55 * swell)
                    l = v * (1 - max(0, pan) * 0.8); r = v * (1 + min(0, pan) * 0.8)
                    let idle = sin(Float(2 * Double.pi * 55 * t)) * 0.05
                    l += idle; r += idle
                case .supermarket:
                    let hum = sin(Float(2 * Double.pi * 120 * t)) * 0.10 + sin(Float(2 * Double.pi * 240 * t)) * 0.05
                    let rattle = (i % 2205 < 120) ? n * 0.10 : 0
                    l = hum + lp * 0.08 + rattle; r = hum + lp * 0.08 - rattle
                case .rain:
                    let drip = (i % 44100 < 900) ? sin(Float(2 * Double.pi * 1400 * t)) * Float(exp(-Double(i % 44100) / 3000)) * 0.15 : 0
                    l = n * 0.16 + lp * 0.10 + drip; r = noise() * 0.16 + lp * 0.10
                case .house:
                    let fridge = sin(Float(2 * Double.pi * 100 * t)) * 0.045
                    let breath = Float(0.5 + 0.5 * sin(2 * Double.pi * t / 4)) * lp * 0.06
                    l = fridge + breath; r = fridge + breath * 0.8
                case .cane:
                    let bird = (i % 88200 < 6000) ? sin(Float(2 * Double.pi * (2400 + 600 * sin(2 * Double.pi * t * 8)) * t)) * 0.05 : 0
                    l = lp * 0.10 + bird; r = lp * 0.10 - bird
                case .dream:
                    let echo = Float(sin(2 * Double.pi * t / 6))
                    l = lp * 0.18 * (0.6 + 0.4 * echo); r = lp * 0.18 * (0.6 - 0.4 * echo)
                case .lidar:
                    l = lp * 0.03; r = lp * 0.03
                }
            }
            ch[0][i] = max(-0.95, min(0.95, l))
            if fmt.channelCount > 1 { ch[1][i] = max(-0.95, min(0.95, r)) }
        }
        applyEarlyReflections(buf)
        return buf
    }

    /// One clear early reflection off the nearest wall/building, delayed by
    /// the room preset and swapped left-right as real reflections arrive
    /// from the opposite side. Baked into generated buffers; the reverb
    /// unit adds the longer tail live.
    private func applyEarlyReflections(_ buf: AVAudioPCMBuffer) {
        guard let preset = currentPreset, let ch = buf.floatChannelData,
              buf.format.channelCount > 1 else { return }
        let delay = Int(buf.format.sampleRate * preset.earlyReflectionMs / 1000)
        let n = Int(buf.frameLength)
        guard delay > 0, delay < n else { return }
        var i = n - 1
        while i >= delay {
            ch[0][i] = max(-0.95, min(0.95, ch[0][i] + ch[1][i - delay] * preset.reflectionGain))
            ch[1][i] = max(-0.95, min(0.95, ch[1][i] + ch[0][i - delay] * preset.reflectionGain))
            i -= 1
        }
    }

    /// The looping ambience is analysed window by window and felt, so a
    /// traffic swell, rain bed or dream echo is transformed from the sound
    /// itself, not from a timer pretending to be the sound.
    private func startLoopHapticWindows(scene: SceneID) {
        loopWindowTimer?.invalidate(); loopWindowIndex = 0
        loopWindowTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            guard let self, let buf = self.loopBuffer, let fmt = self.format,
                  let src = buf.floatChannelData else { return }
            let windowFrames = AVAudioFrameCount(fmt.sampleRate * 0.3)
            guard let window = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: windowFrames),
                  let dst = window.floatChannelData else { return }
            window.frameLength = windowFrames
            let total = Int(buf.frameLength)
            let start = (self.loopWindowIndex * Int(windowFrames)) % max(1, total)
            self.loopWindowIndex += 1
            for i in 0..<Int(windowFrames) {
                let idx = (start + i) % total
                dst[0][i] = src[0][idx]
                if fmt.channelCount > 1 { dst[1][i] = src[1][idx] }
            }
            AudioToHaptics.shared.feel(buffer: window, name: "\(scene.title) ambience")
        }
    }

    func playTone(freq: Double, seconds: Double = 0.5, pan: Float = 0) {
        if engine == nil {
            // Learn sounds / LiDAR cues before a scene: start a quiet engine.
            configureSession()
            do { try startEngine(scene: .lidar) } catch {
                onEvent?("Tone unavailable: \(error.localizedDescription)")
                return
            }
        }
        guard let eventPlayer, let buf = makeBuffer(seconds: seconds, recipe: .tone(freq: freq, seconds: seconds, pan: pan)) else { return }
        AudioToHaptics.shared.feel(buffer: buf, name: "Tone \(Int(freq)) hertz",
                                   azimuth: pan * 80, distance: 1.2)
        eventPlayer.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        eventPlayer.volume = volume
        if !eventPlayer.isPlaying { eventPlayer.play() }
    }
    func playTick() {
        guard let eventPlayer, let buf = makeBuffer(seconds: 0.12, recipe: .tick) else { return }
        AudioToHaptics.shared.feel(buffer: buf, name: "Cane or signal tick")
        eventPlayer.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        if !eventPlayer.isPlaying { eventPlayer.play() }
    }

    private func startEvents(scene: SceneID) {
        eventTimer?.invalidate(); tickCount = 0
        let interval: Double = (scene == .cane || scene == .street) ? 0.92 : 2.4
        eventTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.tickCount += 1
            switch scene {
            // No hand-coded haptic triggers: each sound below is analysed
            // and transformed into touch by AudioToHaptics as it plays.
            case .street:
                self.playTick()
                if self.tickCount % 8 == 0 { self.playTone(freq: 880, seconds: 0.25) }
                if self.tickCount % 16 == 0 { self.playTrafficPass() }
            case .cane:
                self.playTick()
                if self.tickCount % 6 == 0 { self.playTone(freq: 660, seconds: 0.18) }
            case .supermarket:
                if self.tickCount % 3 == 0 { self.playTone(freq: 1320, seconds: 0.14, pan: 0.4) }
            case .rain:
                if self.tickCount % 5 == 0 { self.playTone(freq: 1400, seconds: 0.3, pan: -0.5) }
            case .house:
                self.playTick()
            case .dream:
                self.playTone(freq: 196, seconds: 2.2, pan: Float(sin(Double(self.tickCount))))
            case .lidar:
                break
            }
        }
    }

    /// A vehicle passing: pan sweeps across, loudness follows
    /// inverse-square distance, and pitch falls through the Doppler shift
    /// as it goes from approaching to leaving. Felt through the transformer.
    func playTrafficPass() {
        if engine == nil {
            configureSession()
            do { try startEngine(scene: .street) } catch {
                onEvent?("Traffic pass unavailable: \(error.localizedDescription)"); return
            }
        }
        guard let eventPlayer, let fmt = format else { return }
        let seconds = 3.0
        let frames = AVAudioFrameCount(fmt.sampleRate * seconds)
        guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, frameCapacity: frames),
              let ch = buf.floatChannelData else { return }
        buf.frameLength = frames
        var seed: UInt64 = 987654321
        var lp: Float = 0, phase: Double = 0
        for i in 0..<Int(frames) {
            let t = Double(i) / fmt.sampleRate
            let progress = t / seconds                    // 0 approaching, 1 leaving
            let azimuth = Float(-80 + progress * 160)
            let distance = Float(3 + abs(progress - 0.5) * 36)
            let source = SoundSource(azimuth: azimuth, elevation: -4, distance: distance)
            let approach = Float((0.5 - progress) * 24)   // m/s toward, then away
            phase += 2 * Double.pi * 72 * source.doppler(approachSpeed: approach) / fmt.sampleRate
            seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17
            let noise = Float(Int64(bitPattern: seed % 2000000)) / 1000000.0 - 1.0
            lp += (0.05 + source.brightness * 0.2) * (noise - lp)
            let v = (lp * 1.6 + sin(Float(phase)) * 0.22) * source.gain * 2.2
            let pan = source.pan(headAzimuth: headAzimuth)
            ch[0][i] = max(-0.95, min(0.95, v * (1 - max(0, pan))))
            if fmt.channelCount > 1 { ch[1][i] = max(-0.95, min(0.95, v * (1 + min(0, pan)))) }
        }
        applyEarlyReflections(buf)
        AudioToHaptics.shared.feel(buffer: buf, name: "Traffic passing", distance: 6)
        eventPlayer.scheduleBuffer(buf, at: nil, options: [], completionHandler: nil)
        eventPlayer.volume = volume
        if !eventPlayer.isPlaying { eventPlayer.play() }
    }

    /// Calibration and sound-to-haptics test sounds. Each is a real sound
    /// analysed and transformed, so Charlie hears and feels the mapping.
    func playTest(_ kind: String) {
        switch kind {
        case "traffic": playTrafficPass()
        case "rain":
            play(scene: .rain)
        case "cane":
            playTick()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { self.playTick() }
        case "scanner":
            playTone(freq: 1320, seconds: 0.14, pan: 0.4)
        case "dream":
            playTone(freq: 174, seconds: 2.4, pan: -0.3)
        case "left":
            playTone(freq: 440, seconds: 0.7, pan: -1)
        case "right":
            playTone(freq: 440, seconds: 0.7, pan: 1)
        case "centre":
            playTone(freq: 440, seconds: 0.7, pan: 0)
        default:
            playTone(freq: 440, seconds: 0.5, pan: 0)
        }
    }

    private func startFallback(scene: SceneID) {
        // Generated WAV in memory, looped by plain player.
        let sr = 44100.0, seconds = 6.0
        let frames = Int(sr * seconds)
        var data = Data()
        var seed: UInt64 = 12345
        func noise() -> Float { seed ^= seed << 13; seed ^= seed >> 7; seed ^= seed << 17; return Float(Int64(bitPattern: seed % 2000000)) / 1000000.0 - 1.0 }
        var samples: [Int16] = []
        var lp: Float = 0
        for i in 0..<frames {
            let t = Double(i) / sr; let n = noise(); lp += 0.08 * (n - lp)
            let v: Float
            switch scene {
            case .street: v = lp * Float(0.4 + 0.4 * sin(2 * Double.pi * t / 6))
            case .rain: v = n * 0.18
            case .house: v = sin(Float(2 * Double.pi * 100 * t)) * 0.06 + lp * 0.05
            default: v = lp * 0.2
            }
            samples.append(Int16(max(-1, min(1, v)) * 30000))
            samples.append(Int16(max(-1, min(1, v * 0.9)) * 30000))
        }
        let byteCount = samples.count * 2
        func append32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func append16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append("RIFF".data(using: .ascii)!); append32(UInt32(36 + byteCount))
        data.append("WAVEfmt ".data(using: .ascii)!); append32(16); append16(1); append16(2)
        append32(44100); append32(44100 * 4); append16(4); append16(16)
        data.append("data".data(using: .ascii)!); append32(UInt32(byteCount))
        samples.withUnsafeBytes { data.append(Data($0)) }
        do {
            fallbackPlayer = try AVAudioPlayer(data: data)
            fallbackPlayer?.numberOfLoops = -1
            fallbackPlayer?.volume = volume
            fallbackPlayer?.play()
        } catch {
            onEvent?("Fallback player also failed: \(error.localizedDescription). No scene sound; speech and haptics still work.")
        }
    }

    func stop(announce: Bool = true) {
        eventTimer?.invalidate(); eventTimer = nil
        loopWindowTimer?.invalidate(); loopWindowTimer = nil
        loopBuffer = nil
        if let eng = engine {
            eng.inputNode.removeTap(onBus: 0)
            loopPlayer?.stop(); eventPlayer?.stop()
            eng.stop()
        }
        engine = nil; loopPlayer = nil; eventPlayer = nil; sampler = nil; format = nil; eq = nil; reverb = nil
        fallbackPlayer?.stop(); fallbackPlayer = nil
        isPlaying = false; currentScene = nil
        if announce { onEvent?("Scene stopped.") }
    }

    // MARK: Soundfont (ship-empty import)
    func loadSoundfont(url: URL, program: UInt8 = 42) -> String {
        if engine == nil {
            configureSession()
            do { try startEngine(scene: .lidar) } catch { return "Could not start audio for soundfont: \(error.localizedDescription)" }
        }
        guard let sampler else { return "Sampler unavailable." }
        do {
            try sampler.loadSoundBankInstrument(at: url, program: program, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))
            return "Soundfont loaded: \(url.lastPathComponent), program \(program). Press Test soundfont."
        } catch {
            return "Soundfont failed to load: \(error.localizedDescription). SF2 files only; SF3 will not load."
        }
    }
    func testSoundfont() {
        guard let sampler else { onEvent?("No soundfont loaded yet. Import an SF2 first."); return }
        playTone(freq: 130.8, seconds: 1.0, pan: 0)
        sampler.startNote(48, withVelocity: 100, onChannel: 0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { sampler.stopNote(48, onChannel: 0) }
    }
}
