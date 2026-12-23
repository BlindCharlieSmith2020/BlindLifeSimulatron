import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var announcer = Announcer()
    @StateObject private var audio = SceneAudio()
    @StateObject private var motion = MotionManager()
    @StateObject private var lidar = LiDARManager()
    @StateObject private var imports = ImportManager()
    @StateObject private var dualSense = DualSenseWatcher()
    @AppStorage("volume") private var volume: Double = 0.85
    @AppStorage("hapticsOn") private var hapticsOn: Bool = true
    @AppStorage("hapticIntensity") private var hapticIntensity: Double = 0.9
    @AppStorage("micLayer") private var micLayer: Bool = false
    @AppStorage("soundToHaptics") private var soundToHaptics: Bool = true
    @AppStorage("hapticStrength") private var hapticStrength: Double = 0.9
    @AppStorage("hapticSensitivity") private var hapticSensitivity: Double = 1.0
    @AppStorage("hapticSpectrum") private var hapticSpectrum: String = HapticSpectrum.full.rawValue
    @AppStorage("micToHaptics") private var micToHaptics: Bool = false
    @ObservedObject private var transformer = AudioToHaptics.shared
    @AppStorage("seenDisclaimer") private var seenDisclaimer: Bool = false
    @State private var showingImporter = false
    @State private var showingDisclaimer = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(announcer.status)
                        .accessibilityLabel("Status. \(announcer.status)")
                    if audio.isPlaying {
                        Button("Stop scene") { stopAll() }
                            .accessibilityHint("Stops the current scene, LiDAR and motion")
                    }
                } header: { Text("Blind Life Simulatron, version 7.7.7.7, build 7777") }

                Section {
                    ForEach(SceneID.allCases) { scene in
                        VStack(alignment: .leading, spacing: 6) {
                            Button(scene.title) { start(scene) }
                                .accessibilityHint(scene.summary)
                            Text(scene.summary).font(.footnote)
                            Button("What to listen for: \(scene.title)") { announcer.say(scene.listenFor) }
                                .font(.footnote)
                        }
                    }
                } header: { Text("Scenes") } footer: {
                    Text("Simulator and experience only. Never navigation, never at a real crossing. Your cane or guide dog remains primary.")
                }

                Section("LiDAR Room controls") {
                    Button("Speak depth readout") { announcer.say(lidar.grid.spoken) }
                    Button("Stop LiDAR Room") { lidar.stop(); announcer.say("LiDAR Room stopped.") }
                    Text("Glass can read as a gap. An opening tick means opening or glass: check with your cane.")
                        .font(.footnote)
                }

                Section("Learn sounds") {
                    Button("Wall tone, centre") { audio.playTone(freq: 220, seconds: 0.8, pan: 0); announcer.say("Wall ahead: low centred tone, rising as you approach.", speak: false) }
                    Button("Wall tone, left") { audio.playTone(freq: 220, seconds: 0.8, pan: -0.85); announcer.say("Wall on your left.", speak: false) }
                    Button("Gap double tick") { audio.playTest("cane"); announcer.say("Gap or glass double tick. Then silence shaped like a door. The tick sound itself is transformed into the taps you feel.", speak: false) }
                    Button("Head-height triple tick") { audio.playTone(freq: 1560, seconds: 0.3); announcer.say("Head-height obstacle: a bright high tone, so it feels crisp and sharp.", speak: false) }
                    Button("Cane tap") { audio.playTick(); announcer.say("Cane tap, heard and felt together because the sound becomes the haptic.", speak: false) }
                    Button("How the sound world is built") { announcer.say("Every sound has a place: left or right, above or below, near or far. Near sounds are louder and brighter. Far sounds are quieter and lose their top end, as air absorbs it. Walls muffle sounds behind them. Each place has its own echo: a street throws one reflection off buildings, a supermarket bounces brightly, a house is small and close, rain outdoors has almost no echo, and the dream space echoes for a long time. Traffic passing falls in pitch as it leaves you. Turning your head turns the sound world the other way. No ducking: speech and scenes mix, and volume balances them.") }
                    Button("How sounds become haptics") { announcer.say("Loudness becomes strength. Bright sounds feel crisp, deep rumbles feel soft and rolling. Sudden sounds, like a cane tap or scanner beep, become taps. Rhythm in the sound becomes rhythm in your hand. Left sounds feel rounder, right sounds crisper, centre sounds fullest, because the iPhone has one haptic motor. With a DualSense, left and right really move between the handles.") }
                }

                Section("Soundfont, ship-empty") {
                    Text("Blind Life Simulatron ships with no soundfont. Import your own SF2; it stays on this device. SF3 will not load.")
                        .font(.footnote)
                    Button("Import SF2 soundfont") { showingImporter = true }
                    ForEach(imports.soundfonts) { file in
                        VStack(alignment: .leading) {
                            Text("\(file.name), \(String(format: "%.1f", file.sizeMB)) megabytes")
                            HStack {
                                Button("Load \(file.name)") { announcer.say(audio.loadSoundfont(url: file.url)) }
                                Button("Delete \(file.name)", role: .destructive) { announcer.say(imports.delete(file)) }
                            }
                        }
                    }
                    Button("Test soundfont") { audio.testSoundfont(); announcer.say("Testing soundfont cello note.", speak: false) }
                    Button("Refresh soundfont list") {
                        imports.refresh()
                        announcer.say("\(imports.soundfonts.count) soundfonts found in Blind Life Simulatron documents and subfolders.")
                    }
                }

                Section("Settings") {
                    VStack(alignment: .leading) {
                        Text("Scene volume \(Int(volume * 100)) percent")
                        Slider(value: $volume, in: 0...1) { editing in
                            if !editing { audio.volume = Float(volume); announcer.say("Volume \(Int(volume * 100)) percent.", speak: false) }
                        }
                    }
                    Toggle("Haptics", isOn: $hapticsOn)
                        .onChange(of: hapticsOn) { Haptics.shared.enabled = $0 }
                    VStack(alignment: .leading) {
                        Text("Haptic intensity \(Int(hapticIntensity * 100)) percent")
                        Slider(value: $hapticIntensity, in: 0.1...1) { editing in
                            if !editing { Haptics.shared.intensity = Float(hapticIntensity); Haptics.shared.tap() }
                        }
                    }
                    Toggle("Microphone reactive layer", isOn: $micLayer)
                        .accessibilityHint("Optional. Blends your real surroundings under the scene. Turning this on requests microphone permission. Restart the scene after changing.")
                        .onChange(of: micLayer) { on in
                            guard on else { announcer.say("Microphone layer off."); return }
                            announcer.say("Requesting microphone permission.")
                            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                                DispatchQueue.main.async {
                                    announcer.say(granted ? "Microphone permission granted. Start a scene to hear your real surroundings." : "Microphone permission not granted. In LiveContainer, check Settings, Privacy and Security, Microphone, LiveContainer.")
                                    if !granted { micLayer = false }
                                }
                            }
                        }
                    Toggle("Sound-to-haptics", isOn: $soundToHaptics)
                        .accessibilityHint("Transforms scene sounds into haptics through the iPhone haptic engine")
                        .onChange(of: soundToHaptics) { AudioToHaptics.shared.enabled = $0 }
                    VStack(alignment: .leading) {
                        Text("Sound-to-haptics strength \(Int(hapticStrength * 100)) percent")
                        Slider(value: $hapticStrength, in: 0.1...1.5) { editing in
                            if !editing { AudioToHaptics.shared.strength = Float(hapticStrength); audio.playTest("cane") }
                        }
                    }
                    VStack(alignment: .leading) {
                        Text("Sound-to-haptics sensitivity \(Int(hapticSensitivity * 100)) percent")
                        Slider(value: $hapticSensitivity, in: 0.2...2.0) { editing in
                            if !editing { AudioToHaptics.shared.sensitivity = Float(hapticSensitivity); audio.playTest("scanner") }
                        }
                    }
                    Picker("Haptic spectrum", selection: $hapticSpectrum) {
                        ForEach(HapticSpectrum.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .onChange(of: hapticSpectrum) { AudioToHaptics.shared.spectrum = HapticSpectrum(rawValue: $0) ?? .full }
                    Toggle("Microphone sounds to haptics", isOn: $micToHaptics)
                        .accessibilityHint("Optional. Your real surroundings are transformed into touch. Needs the microphone layer on.")
                        .onChange(of: micToHaptics) { AudioToHaptics.shared.microphoneToHaptics = $0 }
                    Text("No music ducking: scenes and speech mix; use volume to balance.")
                        .font(.footnote)
                }

                Section("Calibration") {
                    Text("Headphones on. Each check is heard and felt together.")
                        .font(.footnote)
                    Button("Left ear check") { audio.playTest("left"); announcer.say("Left. The tone should be in your left ear and feel rounder.", speak: false) }
                    Button("Centre check") { audio.playTest("centre"); announcer.say("Centre. Equal in both ears, fullest in your hand.", speak: false) }
                    Button("Right ear check") { audio.playTest("right"); announcer.say("Right. The tone should be in your right ear and feel crisper.", speak: false) }
                    Button("Haptic strength check") { audio.playTest("cane"); announcer.say("Cane taps at your current strength. Adjust Sound-to-haptics strength in Settings if too soft or too strong.", speak: false) }
                }

                Section("Sound-to-haptics tests") {
                    Button("Test traffic pass") { audio.playTest("traffic"); announcer.say("Traffic passing left to right, pitch falling, rumble swelling then fading in your hand.", speak: false) }
                    Button("Test rain") { audio.playTest("rain"); announcer.say("Rain Walk playing. The rain bed itself becomes a soft rolling feel.", speak: false) }
                    Button("Test cane tap") { audio.playTest("cane"); announcer.say("Two cane taps, crisp in your hand.", speak: false) }
                    Button("Test scanner beep") { audio.playTest("scanner"); announcer.say("Scanner beep, bright and sharp in your hand.", speak: false) }
                    Button("Test dream swell") { audio.playTest("dream"); announcer.say("Dream swell, slow and soft, rising and falling.", speak: false) }
                    Button("Speak last transformed sound") { announcer.say(transformer.lastSlice?.spoken ?? "No sound transformed yet. Play a scene or a test first.") }
                }

                Section("Diagnostics") {
                    Button("Speak diagnostics") { announcer.say(diagnostics) }
                    Text(diagnostics).font(.footnote)
                }

                Section("Safety") {
                    Button("Hear the safety disclaimer") { announcer.say(disclaimer) }
                }
            }
            .navigationTitle("Blind Life Simulatron")
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: [.data], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first { announcer.say("Importing \(url.lastPathComponent)."); announcer.say(imports.importSF2(from: url)) }
                case .failure(let error):
                    announcer.say("Import failed loudly: \(error.localizedDescription)")
                }
            }
            .alert("Blind Life Simulatron safety", isPresented: $showingDisclaimer) {
                Button("I understand") { seenDisclaimer = true }
            } message: { Text(disclaimer) }
            .onAppear {
                Haptics.shared.prepare()
                Haptics.shared.enabled = hapticsOn
                Haptics.shared.intensity = Float(hapticIntensity)
                audio.volume = Float(volume)
                audio.onEvent = { announcer.say($0) }
                lidar.audio = audio
                lidar.onCue = { announcer.say($0, speak: false) }
                motion.onUpdate = { tilt, pan in audio.setTilt(tilt); audio.setPanOffset(pan) }
                motion.onHeadOrientation = { azimuth, elevation in
                    audio.setHeadOrientation(azimuthDegrees: azimuth, elevationDegrees: elevation)
                }
                AudioToHaptics.shared.enabled = soundToHaptics
                AudioToHaptics.shared.strength = Float(hapticStrength)
                AudioToHaptics.shared.sensitivity = Float(hapticSensitivity)
                AudioToHaptics.shared.spectrum = HapticSpectrum(rawValue: hapticSpectrum) ?? .full
                AudioToHaptics.shared.microphoneToHaptics = micToHaptics
                dualSense.onStop = { stopAll() }
                dualSense.onNextScene = { announcer.say("DualSense Cross pressed. Choose a scene in the list, or Circle to stop.") }
                dualSense.start()
                imports.refresh()
                if !seenDisclaimer { showingDisclaimer = true; announcer.say(disclaimer) }
            }
            .onDisappear { stopAll(); dualSense.stop() }
        }
    }

    private var disclaimer: String {
        "Blind Life Simulatron is a simulator and listening experience. It is never a navigation aid and must never be used at a real road crossing. LiDAR cannot see glass reliably, and a glass door can read as an opening. Your cane or guide dog remains primary, always."
    }
    private var diagnostics: String {
        let route = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portName }.joined(separator: ", ")
        let mic = AVAudioSession.sharedInstance().recordPermission == .granted ? "granted" : "not granted"
        return "\(AudioToHaptics.shared.diagnostics) Acoustic space: \(audio.currentPreset?.spoken ?? "no scene playing yet"). LiDAR scene depth: \(LiDARManager.lidarAvailable ? "available" : "not available, camera brightness fallback"). \(motion.diagnostics) Microphone permission: \(mic). Audio output: \(route.isEmpty ? "unknown" : route). DualSense: \(dualSense.connectedName ?? "not connected, optional"). Soundfonts imported: \(imports.soundfonts.count)."
    }
    private func start(_ scene: SceneID) {
        if scene == .street { announcer.say("Street Crossing simulator. Never use this at a real crossing.") }
        audio.micEnabled = micLayer
        if micLayer {
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                DispatchQueue.main.async {
                    if !granted { announcer.say("Microphone permission denied. Scene will play without the microphone layer.") }
                    audio.micEnabled = granted
                    begin(scene)
                }
            }
        } else {
            begin(scene)
        }
    }
    private func begin(_ scene: SceneID) {
        motion.start()
        audio.play(scene: scene)
        if scene == .lidar {
            lidar.start()
        } else {
            lidar.stop()
        }
        announcer.say("\(scene.title) playing. \(scene.listenFor) Stop scene button ends it.")
    }
    private func stopAll() {
        audio.stop(announce: false)
        lidar.stop()
        motion.stop()
        announcer.say("Stopped.")
    }
}
