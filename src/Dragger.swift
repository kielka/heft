import AppKit
import ApplicationServices

final class Dragger {
    static let shared = Dragger()

    var key: CGEventFlags = .maskCommand
    var moveEnabled = true
    var resizeEnabled = true
    var ignoredApps: Set<String> = [] // bundle ids
    var paused = false { didSet { hoverSettingsChanged(); numpad.reset() } } // not saved, Heft always starts active
    var dragged: (_ resized: Bool, _ withoutClicking: Bool) -> Void = { _, _ in } // called after every finished drag
    var hoverKey: CGEventFlags? { didSet { hoverSettingsChanged() } } // moving without clicking, nil = off
    let numpad = Numpad()

    private var tap: CFMachPort?
    private var keyTap: CFMachPort?
    private var flagsTap: CFMachPort?
    private var moveTap: CFMachPort?
    private var scrollTap: CFMachPort?
    private var numpadTap: CFMachPort?
    private var window: AXUIElement? { didSet { updateTaps() } } // window is being held
    private var cancelled = false // Esc pressed, ignore everything until the button is up
    private var downEvent: CGEvent? // click holded

    private var mouseStart = CGPoint.zero
    private var frameStart = CGRect.zero
    private var moved = false // left button: moving arount 
    private var resizing = false // right button: changing size
    private var edgeX: CGFloat = 0 // -1 = left edge, 1 = right, 0 no changes
    private var edgeY: CGFloat = 0 // -1 upper edge, 1 lower, 0 no changes
    private var lastJob: Job?
    private var originFrame = CGRect.zero // Esc goes back to this one
    private var didResize = false

    // moving without clicking
    private enum Hover {
        case idle // keys are not pressed
        case armed // keys pressed, waiting for the cursor to move
        case holding // window follows the cursor
        case blocked // interrupted, wait until the keys are released
    }
    private var hover = Hover.idle { didSet { updateTaps() } }
    private var hoverStart = CGPoint.zero
    private var canResize = false
    private var scrolled = false // size changed by scrolling, so frameStart is only what we asked for
    private var ownsScroll = false { didSet { updateTaps() } } // the rest of this gesture is not for the app
    private let modifiers: CGEventFlags = [.maskCommand, .maskAlternate, .maskControl, .maskShift]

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
        startExtraTaps()
        return true
    }

    // these are turned on only when needed, see updateTaps
    private func startExtraTaps() {
        let hoverCallback: CGEventTapCallBack = { _, type, event, _ in
            Dragger.shared.handleHover(type, event)
            if type == .flagsChanged { Dragger.shared.handleNumpadModifiers(event) }
            return Unmanaged.passUnretained(event)
        }
        keyTap = extraTap([.keyDown]) { _, type, event, _ in
            Dragger.shared.handleKey(type, event) ? Unmanaged.passUnretained(event) : nil
        }
        flagsTap = extraTap([.flagsChanged], hoverCallback)
        moveTap = extraTap([.mouseMoved], hoverCallback)
        scrollTap = extraTap([.scrollWheel]) { _, type, event, _ in
            Dragger.shared.handleScroll(type, event) ? Unmanaged.passUnretained(event) : nil
        }
        numpadTap = extraTap([.keyDown, .keyUp]) { _, type, event, _ in
            Dragger.shared.handleNumpad(type, event) ? Unmanaged.passUnretained(event) : nil
        }
        numpad.tapNeeded = { [weak self] in self?.updateTaps() }
        numpad.findWindow = { [weak self] in self?.activeWindow() }
        numpad.move = { [weak self] window, frame in
            self?.schedule(Job(window: window, frame: frame, resize: false, edgeX: 0, edgeY: 0))
        }
        updateTaps()
    }

    private func extraTap(_ types: [CGEventType], _ callback: @escaping CGEventTapCallBack) -> CFMachPort? {
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << CGEventMask($1.rawValue)) },
            callback: callback,
            userInfo: nil
        ) else { return nil }
        CGEvent.tapEnable(tap: tap, enable: false)
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0), .commonModes)
        return tap
    }

    // we listen to the keyboard and cursor only while a window is held or about to be
    private func updateTaps() {
        let hovering = hover == .armed || hover == .holding
        let taps = [
            (keyTap, window != nil || hovering), (moveTap, hovering),
            (scrollTap, hovering || ownsScroll), (flagsTap, (hoverKey != nil || numpad.key != nil) && !paused),
            (numpadTap, numpad.needsTap),
        ]
        for (tap, wanted) in taps {
            if let tap = tap, CGEvent.tapIsEnabled(tap: tap) != wanted { CGEvent.tapEnable(tap: tap, enable: wanted) }
        }
    }

    // a tap that was too slow gets turned off by the system
    private func extraTapDisabled(_ type: CGEventType) -> Bool {
        guard type == .tapDisabledByTimeout || type == .tapDisabledByUserInput else { return false }
        guard AXIsProcessTrusted() else { exit(0) }
        updateTaps()
        return true
    }

    // true if event has go deeper
    private func handleKey(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if extraTapDisabled(type) { return true }
        let esc: Int64 = 53
        guard let window = window, event.getIntegerValueField(.keyboardEventKeycode) == esc else {
            // it was a keyboard shortcut, not moving
            if hover != .idle { endHover(.blocked) }
            return true
        }
        if !cancelled {
            cancelled = true
            // put the window back where it was
            let job = Job(window: window, frame: originFrame, resize: didResize, edgeX: -1, edgeY: -1)
            lastJob = job
            if moved { schedule(job) }
        }
        return false
    }

    private func handleNumpadModifiers(_ event: CGEvent) {
        if !paused { numpad.modifiersChanged(event.flags.intersection(modifiers)) }
    }

    // true if event has go deeper
    private func handleNumpad(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput { numpad.reset() }
        if extraTapDisabled(type) { return true }
        return numpad.handle(type, event)
    }

    // the one that would get the typed text, nil if we should not touch it
    private func activeWindow() -> (AXUIElement, CGRect)? {
        guard window == nil || hover == .holding, // not while dragging with the button
              let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let element = AXUIElementCreateApplication(app.processIdentifier)
        guard let found = elementAttribute(element, "AXFocusedWindow") ?? elementAttribute(element, "AXMainWindow"),
              movable(found) != nil, !isIgnored(found) else { return nil }
        // both can use the same modifier keys, the cursor should not move a window now
        if hover != .idle { endHover(.blocked) }
        queue.sync {} // the previous step could still be on its way
        return frame(of: found).map { (found, $0) }
    }

    // keys pressed or released, or cursor moved while they are pressed
    private func handleHover(_ type: CGEventType, _ event: CGEvent) {
        if extraTapDisabled(type) { return }
        let pressed = event.flags.intersection(modifiers)
        guard let key = hoverKey, !paused, pressed.subtracting(.maskShift) == key else {
            if hover != .idle { endHover(.idle) }
            return
        }
        let point = event.location
        let wantsResize = pressed.contains(.maskShift)

        switch hover {
        case .idle:
            hoverStart = point
            hover = window == nil ? .armed : .blocked // blocked = already dragging with the button

        case .armed:
            // small moves do not count, so the window does not jump by accident
            guard type == .mouseMoved, hypot(point.x - hoverStart.x, point.y - hoverStart.y) >= 8 else { return }
            guard let found = findWindow(at: point), !isIgnored(found), let startFrame = frame(of: found) else {
                hover = .blocked
                return
            }
            canResize = isSettable(found, "AXSize")
            guard canResize || !wantsResize else {
                hover = .blocked
                return
            }
            hold(found, startFrame, at: point, resize: wantsResize)
            moved = true
            hover = .holding
            focus(found)

        case .holding:
            guard let window = window, !cancelled else { return }
            if (wantsResize != resizing && canResize) || (scrolled && type == .mouseMoved) {
                // shift pressed or released on the way (or scrolled), continue from the current frame
                scrolled = false
                queue.sync {}
                frameStart = frame(of: window) ?? frameStart
                mouseStart = point
                resizing = wantsResize && canResize
                if resizing {
                    didResize = true
                    pickEdges(at: point, in: frameStart)
                }
            } else if type == .mouseMoved {
                update(window, to: point)
            }

        case .blocked:
            break
        }
    }

    // scrolling while the keys are pressed resizes the window from its center
    // true if event has go deeper
    private func handleScroll(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if extraTapDisabled(type) { return true }
        let phase = event.getIntegerValueField(.scrollWheelEventScrollPhase)
        let momentum = event.getIntegerValueField(.scrollWheelEventMomentumPhase)
        let rest = momentum != 0 || [2, 4, 8].contains(phase) // changed, ended, cancelled

        // keys are up (or fingers are), but the gesture goes on: do not scroll the app with it
        if ownsScroll && rest && (momentum != 0 || hover != .holding) {
            if momentum == 3 { ownsScroll = false } // ended
            return false
        }
        if ownsScroll && !rest { ownsScroll = false }
        guard momentum == 0, hover == .armed || hover == .holding else { return true }
        if cancelled && hover == .holding { return false }

        let (taller, wider) = scrollAmount(event)
        guard taller != 0 || wider != 0 else { return hover == .armed }

        let point = event.location
        if hover == .armed {
            guard let found = findWindow(at: point), !isIgnored(found), isSettable(found, "AXSize"),
                  let startFrame = frame(of: found) else {
                hover = .blocked
                return true
            }
            canResize = true
            hold(found, startFrame, at: point, resize: false)
            moved = true
            hover = .holding
            focus(found)
        }
        ownsScroll = event.getIntegerValueField(.scrollWheelEventIsContinuous) != 0
        guard let window = window, canResize else { return false }

        frameStart = scaled(lastJob?.frame ?? frameStart, taller: taller, wider: wider, limit: screenSize(at: point))
        mouseStart = point
        didResize = true
        scrolled = true
        let job = Job(window: window, frame: frameStart, resize: true, edgeX: 0, edgeY: 0, centered: true)
        lastJob = job
        schedule(job)
        return false
    }

    // up = taller, right = wider, also with natural scrolling
    private func scrollAmount(_ event: CGEvent) -> (taller: CGFloat, wider: CGFloat) {
        let vertical = CGFloat(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis1))
        let horizontal = CGFloat(event.getDoubleValueField(.scrollWheelEventPointDeltaAxis2))
        let natural = NSEvent(cgEvent: event)?.isDirectionInvertedFromDevice == true

        // a mouse has one wheel, so shift changes the direction
        let isWheel = event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0
        if isWheel && event.flags.contains(.maskShift) {
            let amount = vertical != 0 ? vertical : horizontal
            return (0, natural ? -amount : amount)
        }
        // fingers never go perfectly straight, so the smaller direction counts only on a clear diagonal
        let taller = abs(vertical) * 2 >= abs(horizontal) ? vertical : 0
        let wider = abs(horizontal) * 2 >= abs(vertical) ? horizontal : 0
        return natural ? (-taller, wider) : (taller, -wider)
    }

    // the center stays in place, not bigger than the screen
    private func scaled(_ frame: CGRect, taller: CGFloat, wider: CGFloat, limit: CGSize) -> CGRect {
        let width = scaled(frame.width, by: wider, min: 200, max: limit.width)
        let height = scaled(frame.height, by: taller, min: 120, max: limit.height)
        return CGRect(x: frame.midX - width / 2, y: frame.midY - height / 2, width: width, height: height)
    }

    private func scaled(_ length: CGFloat, by amount: CGFloat, min smallest: CGFloat, max biggest: CGFloat) -> CGFloat {
        let wanted = length * exp(max(-100, min(100, amount)) * 0.003)
        // a window already outside of the limits does not jump
        return amount > 0 ? max(length, min(wanted, biggest)) : min(length, max(wanted, smallest))
    }

    private func screenSize(at point: CGPoint) -> CGSize {
        var display = CGMainDisplayID()
        var count: UInt32 = 0
        CGGetDisplaysWithPoint(point, 1, &display, &count)
        return CGDisplayBounds(display).size
    }

    private func endHover(_ next: Hover) {
        if hover == .holding {
            if didResize, let job = lastJob { schedule(job) }
            window = nil
            if !cancelled { dragged(didResize, true) }
        }
        hover = next
    }

    private func hoverSettingsChanged() {
        if hover != .idle { endHover(.idle) }
        updateTaps()
    }

    private func hold(_ found: AXUIElement, _ startFrame: CGRect, at point: CGPoint, resize: Bool) {
        numpad.stop()
        window = found
        frameStart = startFrame
        originFrame = startFrame
        mouseStart = point
        moved = false
        cancelled = false
        resizing = resize
        didResize = resize
        scrolled = false
        lastJob = nil
        if resize { pickEdges(at: point, in: startFrame) }
    }

    // moves or resizes the held window
    private func update(_ window: AXUIElement, to point: CGPoint) {
        let dx = point.x - mouseStart.x
        let dy = point.y - mouseStart.y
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
    }

    // true if event has go deeper
    private func handle(_ proxy: CGEventTapProxy, _ type: CGEventType, _ event: CGEvent) -> Bool {
        let isRight = type == .rightMouseDown || type == .rightMouseDragged || type == .rightMouseUp

        // a click takes over from moving without clicking
        if hover != .idle && (type == .leftMouseDown || type == .rightMouseDown) { endHover(.blocked) }

        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if hover != .idle { endHover(.blocked) }
            window = nil
            // once permissions are revoked, an active tap can block clicks, so we quit
            guard AXIsProcessTrusted() else { exit(0) }
            if let tap = tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true

        case _ where window != nil && isRight != resizing:
            return false    // second mouse button during moving -> we ignore: )

        case .leftMouseDown, .rightMouseDown:
            window = nil
            guard !paused, isRight ? resizeEnabled : moveEnabled,
                  event.flags.intersection(modifiers) == key,
                  let found = findWindow(at: event.location),
                  !isIgnored(found),
                  let startFrame = frame(of: found),
                  !isRight || isSettable(found, "AXSize") else { return true }
            hold(found, startFrame, at: event.location, resize: isRight)
            downEvent = event.copy()
            return false

        case .leftMouseDragged, .rightMouseDragged:
            guard let window = window else { return true }
            if cancelled { return false }
            let dx = event.location.x - mouseStart.x
            let dy = event.location.y - mouseStart.y
            if !moved && hypot(dx, dy) < 3 { return false }
            if !moved { focus(window) }
            moved = true
            update(window, to: event.location)
            return false

        case .leftMouseUp, .rightMouseUp:
            guard window != nil else { return true }
            window = nil
            if moved {
                // changing size with delay: so we even up window at the end 
                if resizing, let job = lastJob { schedule(job) }
                if !cancelled { dragged(resizing, false) }
                return false
            }
            if cancelled { return false }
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

    private func pid(of element: AXUIElement) -> pid_t {
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return pid
    }

    private func isIgnored(_ window: AXUIElement) -> Bool {
        guard !ignoredApps.isEmpty,
              let id = NSRunningApplication(processIdentifier: pid(of: window))?.bundleIdentifier else { return false }
        return ignoredApps.contains(id)
    }

    // bring the window to the front and give it the keyboard
    private func focus(_ window: AXUIElement) {
        let app = AXUIElementCreateApplication(pid(of: window))
        workQueue(for: window).async {
            AXUIElementSetAttributeValue(window, "AXMain" as CFString, kCFBooleanTrue)
            AXUIElementPerformAction(window, "AXRaise" as CFString)
            // NSRunningApplication.activate can be ignored when we are in the background, this is not
            AXUIElementSetAttributeValue(app, "AXFrontmost" as CFString, kCFBooleanTrue)
        }
    }

    // our own settings window can only be touched from the main thread
    private func workQueue(for window: AXUIElement) -> DispatchQueue {
        pid(of: window) == getpid() ? .main : queue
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
        var centered = false // the center stays in place, not the edges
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

        workQueue(for: job.window).async {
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
            if job.centered {
                // apps can round the size or have a minimum
                let actual = size(of: job.window) ?? wanted
                origin.x = job.frame.midX - actual.width / 2
                origin.y = job.frame.midY - actual.height / 2
            }
            // moving right or left edge does not move window
            if !job.centered && job.edgeX >= 0 && job.edgeY >= 0 { return }
            // min size case: opposite has to stay in place
            if job.edgeX < 0 || job.edgeY < 0 {
                let actual = size(of: job.window) ?? wanted
                if job.edgeX < 0 { origin.x = job.frame.maxX - actual.width }
                if job.edgeY < 0 { origin.y = job.frame.maxY - actual.height }
            }
        }
        if let value = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(job.window, "AXPosition" as CFString, value)
        }
    }
}
