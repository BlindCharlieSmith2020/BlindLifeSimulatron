# Blind Life Simulatron
Version 7.7.7.7 build 7777 (bundle short version 7.7.7), bundle nz.charlie.byear.
Audio-AR simulator/experience for iOS. Never navigation, never at a real crossing. Cane/guide dog primary.
Ship-empty SF2 import. Original generated sounds only.
See ~/workspace/your_files/ByEar-readme.txt for Charlie's plain-text guide.

0.2.0: lifelike spatial sound configuration (azimuth/elevation/distance,
inverse-square gain, air-absorption lowpass, early reflections, per-place
reverb presets, head-tracked orientation, Doppler traffic, occlusion) and
AudioToHaptics: every scene sound, loop window, cue and optional microphone
slice is analysed (loudness, low/mid/high bands, transients, stereo balance)
and transformed into Core Haptics. Loudness -> intensity, brightness ->
sharpness, onsets -> taps, rhythm -> rhythm. iPhone has one actuator, so
left/right change feel (rounder/crisper); DualSense moves between handles.
