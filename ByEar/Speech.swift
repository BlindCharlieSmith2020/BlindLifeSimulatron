import Foundation
import AVFoundation
import UIKit
final class Announcer: ObservableObject {
 @Published var status: String = "Blind Life Simulatron ready. Simulator and experience only. Never navigation. Your cane or guide dog remains primary."
 private let synth = AVSpeechSynthesizer()
 func say(_ text: String, speak: Bool = true) {
  DispatchQueue.main.async { self.status = text }
  UIAccessibility.post(notification: .announcement, argument: text)
  if speak {
   let u = AVSpeechUtterance(string: text)
   u.rate = AVSpeechUtteranceDefaultSpeechRate
   synth.speak(u)
  }
 }
 func stop() { synth.stopSpeaking(at: .immediate) }
}
