// Heft: przytrzymaj klawisz (domyślnie ⌘) i w dowolnym miejscu okna przeciągnij:
//   lewym przyciskiem myszy, żeby je przesunąć,
//   prawym, żeby zmienić rozmiar (od najbliższego rogu lub krawędzi).
import AppKit
import ApplicationServices

final class Dragger {
    static let shared = Dragger()

    var key: CGEventFlags = .maskCommand

    private var tap: CFMachPort?
    private var window: AXUIElement? // window has been clicked
    private var downEvent: CGEvent? // wstrzymane kliknięcie
    private var downEvent: CGEvent? // click holded

    private var mouseStart = CGPoint.zero
    private var frameStart = CGRect.zero
    private var moved = false // left button: moving arount 
    private var resizing = false // left button: changing size
    private var edgeX: CGFloat = 0 // -1 = left edge, 1 = right, 0 no changes
    private var edgeY: CGFloat = 0 // -1 upper edge, 1 lower, 0 no changes
    private var lastJob: Job?

    // capturing mouse

    func start() -> Bool {
        // max time for capturing mouse (0.3s)
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)

        let types: [CGEventType] = [
            .leftMouseDown, .leftMouseDragged, .leftMouseUp,
            .rightMouseDown, .rightMouseDragged, .rightMouseUp,
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { proxy, type, event, _ in
                Dragger.shared.handle(proxy, type, event) ? Unmanaged.passUnretained(event) : nil
            },
            userInfo: nil
        ) else { return false }

        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    // true if event has go deeper
    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Bool {
        let isRight = type == .rightMouseDown || type == .rightMouseDragged || type == .rightMouseUp

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            window = nil
            // once permissions are revoked, an active tap can block clicks, so we quit
            guard AXIsProcessTrusted() else { exit(0) }
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true

        case _ where window != nil && isRight != resizing:
            return false    // second mouse button during moving -> we ignore: )

        case .leftMouseDown, .rightMouseDown:
            window = nil
            let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]
            guard event.flags.intersection(modifiers) == key,
                  let found = findWindow(at: event.location),
                  let startFrame = frame(of: found),
                  !isRight || isSettable(found, "AXSize") else { return true }
            window = found
            frameStart = startFrame
            mouseStart = event.location
            downEvent = event.copy()
            moved = false
            resizing = isRight
            lastJob = nil
            if isRight { pickEdges(at: event.location, in: startFrame) }
            return false

        case .leftMouseDragged, .rightMouseDragged:
            guard let window = window else { return true }
            let dx = event.location.x - mouseStart.x
            let dy = event.location.y - mouseStart.y
            if !moved && hypot(dx, dy) < 3 { return false }
            moved = true

            var frame = frameStart
            if resizing {
                frame.size.width = stretched(frameStart.width, by: dx, edge: edgeX)
                frame.size.height = stretched(frameStart.height, by: dy, edge: edgeY)
                if edgeX < 0 { frame.origin.x = frameStart.maxX - frame.width }
                if edgeY < 0 { frame.origin.y = frameStart.maxY - frame.height }
            } else {
                frame.origin.x += dx
                frame.origin.y += dy
            }
            let job = Job(window: window, frame: frame, resize: resizing, edgeX: edgeX, edgeY: edgeY)
            lastJob = job
            schedule(job)
            return false

        case .leftMouseUp, .rightMouseUp:
            guard window != nil else { return true }
            window = nil
            if moved {
                // changing size with delay: so we even up window at the end 
                if resizing, let job = lastJob { schedule(job) }
                return false
            }
            // Nie było przeciągania: oddajemy zwykłe kliknięcie z klawiszem.
            downEvent?.tapPostEvent(proxy)
            return true

        default:
            return true
        }
    }

    // dividing into 3x3 fields
    private func pickEdges(at point: CGPoint, in frame: CGRect) {
        let x = (point.x - frame.minX) / max(frame.width, 1)
        let y = (point.y - frame.minY) / max(frame.height, 1)
        edgeX = x < 1.0 / 3 ? -1 : (x > 2.0 / 3 ? 1 : 0)
        edgeY = y < 1.0 / 3 ? -1 : (y > 2.0 / 3 ? 1 : 0)
        if edgeX == 0 && edgeY == 0 { edgeX = x < 0.5 ? -1 : 1 }
    }

    private func stretched(_ length: CGFloat, by delta: CGFloat, edge: CGFloat) -> CGFloat {
        edge == 0 ? length : max(min(length, 80), length + delta * edge)
    }

    // accessability api 
    private func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    private func elementAttribute(_ element: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(element, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private func findWindow(at point: CGPoint) -> AXUIElement? {
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(
            AXUIElementCreateSystemWide(), Float(point.x), Float(point.y), &hit) == .success else { return nil }

        var current = hit
        while let element = current {
            if attribute(element, "AXRole") as? String == "AXWindow" { return movable(element) }
            if let window = elementAttribute(element, "AXWindow") { return movable(window) }
            current = elementAttribute(element, "AXParent")
        }
        return nil
    }

    // revoking if we cant move it
    private func movable(_ window: AXUIElement) -> AXUIElement? {
        let fullScreen = attribute(window, "AXFullScreen") as? Bool ?? false
        return isSettable(window, "AXPosition") && !fullScreen ? window : nil
    }

    private func isSettable(_ window: AXUIElement, _ name: String) -> Bool {
        var settable: DarwinBoolean = false
        AXUIElementIsAttributeSettable(window, name as CFString, &settable)
        return settable.boolValue
    }

    private func position(of window: AXUIElement) -> CGPoint? {
        guard let value = attribute(window, "AXPosition"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    private func size(of window: AXUIElement) -> CGSize? {
        guard let value = attribute(window, "AXSize"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    private func frame(of window: AXUIElement) -> CGRect? {
        guard let origin = position(of: window), let extent = size(of: window) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    // only newest one counts
    private struct Job {
        let window: AXUIElement
        let frame: CGRect
        let resize: Bool
        let edgeX: CGFloat
        let edgeY: CGFloat
    }

    private let queue = DispatchQueue(label: "Heft.move", qos: .userInteractive)
    private let lock = NSLock()
    private var pending: Job?

    private func schedule(_ job: Job) {
        lock.lock()
        let alreadyScheduled = pending != nil
        pending = job
        lock.unlock()
        if alreadyScheduled { return }

        queue.async {
            self.lock.lock()
            let next = self.pending
            self.pending = nil
            self.lock.unlock()
            if let job = next { self.apply(job) }
        }
    }

    private func apply(_ job: Job) {
        var origin = job.frame.origin
        if job.resize {
            var wanted = job.frame.size
            if let value = AXValueCreate(.cgSize, &wanted) {
                AXUIElementSetAttributeValue(job.window, "AXSize" as CFString, value)
            }
            // moving right or left edge does not move window
            if job.edgeX >= 0 && job.edgeY >= 0 { return }
            // min size case: opposite has to stay in place
            let actual = size(of: job.window) ?? wanted
            if job.edgeX < 0 { origin.x = job.frame.maxX - actual.width }
            if job.edgeY < 0 { origin.y = job.frame.maxY - actual.height }
        }
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(job.window, "AXPosition" as CFString, value)
        }
    }
}

// icon in the menu 
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let keys: [(name: String, flag: CGEventFlags)] = [
        ("⌘ Command", .maskCommand),
        ("⌥ Option", .maskAlternate),
        ("⌃ Control", .maskControl),
    ]
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()

    func applicationDidFinishLaunching(_ notification: Notification) {
        for (index, key) in keys.enumerated() {
            let item = NSMenuItem(title: key.name, action: #selector(pickKey(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Zakończ", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
        statusItem.button?.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "Heft")
        selectKey(UserDefaults.standard.integer(forKey: "key"))

        // system request for accessability priveleages
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            if AXIsProcessTrusted() && Dragger.shared.start() { timer.invalidate() }
        }
    }

    @objc private func pickKey(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.tag, forKey: "key")
        selectKey(sender.tag)
    }

    private func selectKey(_ saved: Int) {
        let index = keys.indices.contains(saved) ? saved : 0
        Dragger.shared.key = keys[index].flag
        for item in menu.items where item.action == #selector(pickKey(_:)) {
            item.state = item.tag == index ? .on : .off
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
