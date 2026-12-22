import Foundation
import GameController
final class DualSenseWatcher: ObservableObject {
    @Published var connectedName: String?
    var onStop: (() -> Void)?
    var onNextScene: (() -> Void)?
    private var timer: Timer?
    private var lastCross = false, lastCircle = false
    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.15, repeats: true) { [weak self] _ in
            guard let self else { return }
            let pad = GCController.controllers().first?.extendedGamepad
            self.connectedName = GCController.controllers().first?.vendorName
            guard let pad else { return }
            let cross = pad.buttonA.isPressed, circle = pad.buttonB.isPressed
            if cross && !self.lastCross { self.onNextScene?() }
            if circle && !self.lastCircle { self.onStop?() }
            self.lastCross = cross; self.lastCircle = circle
        }
    }
    func stop() { timer?.invalidate(); timer = nil }
}
