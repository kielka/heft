import AppKit
import ApplicationServices

// moves the active window with the numpad, 8 = up, 9 = up and right and so on
// one press is a small step, holding the key makes the window glide
final class Numpad {
    var key: CGEventFlags? { didSet { reset() } } // nil = off
    var tapNeeded: () -> Void = {} // called when listening to the keyboard starts or stops
    var findWindow: () -> (AXUIElement, CGRect)? = { nil }
    var move: (AXUIElement, CGRect) -> Void = { _, _ in }
    var screens: () -> [CGRect] = Numpad.activeScreens
    var isPressed: (Int64) -> Bool = { CGEventSource.keyState(.hidSystemState, key: CGKeyCode($0)) }

    // keys around 5, which itself does nothing
    private let directions: [Int64: (x: CGFloat, y: CGFloat)] = [
        89: (-1, -1), 91: (0, -1), 92: (1, -1), // 7 8 9
        86: (-1, 0), 88: (1, 0), // 4 6
        83: (-1, 1), 84: (0, 1), 85: (1, 1), // 1 2 3
    ]
    private let step: CGFloat = 10
    private var armed = false // modifier keys are pressed
    private var held: Set<Int64> = [] // numpad keys that are ours until released
    private var target: (window: AXUIElement, frame: CGRect)?
    private var timer: Timer?
    private var started: TimeInterval = 0
    private var lastTick: TimeInterval = 0

    // held keys stay ours after the modifiers are released, otherwise they would start typing digits
    var needsTap: Bool { armed || !held.isEmpty }

    func modifiersChanged(_ pressed: CGEventFlags) {
        armed = key != nil && pressed == key
        if !armed { stop() }
        tapNeeded()
    }

    // true if event has go deeper
    func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        let code = event.getIntegerValueField(.keyboardEventKeycode)
        if type == .keyUp {
            guard held.remove(code) != nil else { return true }
            if held.isEmpty { stop() }
            tapNeeded()
            return false
        }
        if held.contains(code) && event.getIntegerValueField(.keyboardEventAutorepeat) != 0 { return false }
        guard armed, directions[code] != nil else {
            // any other key is a shortcut, not moving
            held.remove(code)
            stop()
            tapNeeded()
            return true
        }
        if target == nil {
            guard let found = findWindow() else { return true }
            target = found
            start()
        }
        held.insert(code)
        push(by: step)
        return false
    }

    // stops the window, but remembers the held keys
    func stop() {
        timer?.invalidate()
        timer = nil
        target = nil
    }

    // forget everything, also when some events could have been missed
    func reset() {
        stop()
        armed = false
        held = []
        tapNeeded()
    }

    private func start() {
        started = ProcessInfo.processInfo.systemUptime
        lastTick = started
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let elapsed = min(now - lastTick, 0.05)
        lastTick = now
        // a short press is only one step
        let gliding = now - started - 0.25
        guard gliding > 0 else { return }
        // password fields can hide the release from us, do not run away
        held = held.filter(isPressed)
        guard !held.isEmpty else {
            stop()
            tapNeeded()
            return
        }
        // starts slow and speeds up for a second
        push(by: CGFloat((300 + 1200 * min(gliding, 1)) * elapsed))
    }

    private func push(by distance: CGFloat) {
        guard let (window, frame) = target else { return }
        let pushes = held.compactMap { directions[$0] }
        let x = max(-1, min(1, pushes.reduce(0) { $0 + $1.x }))
        let y = max(-1, min(1, pushes.reduce(0) { $0 + $1.y }))
        // at the edge of the screen it can still slide along
        for (dx, dy) in [(x, y), (x, 0), (0, y)] where dx != 0 || dy != 0 {
            let next = frame.offsetBy(dx: dx * distance, dy: dy * distance)
            guard isReachable(next) || !isReachable(frame) else { continue }
            target = (window, next)
            move(window, next)
            return
        }
    }

    // a piece of the title bar has to stay on a screen, so the window never gets lost
    private func isReachable(_ frame: CGRect) -> Bool {
        let all = screens()
        return [frame.minY, frame.minY + 30].allSatisfy { y in
            all.contains { screen in
                y >= screen.minY && y < screen.maxY
                    && min(frame.maxX, screen.maxX) - max(frame.minX, screen.minX) >= min(60, frame.width)
            }
        }
    }

    private static func activeScreens() -> [CGRect] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetActiveDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }
}
