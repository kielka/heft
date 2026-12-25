import AppKit
import ApplicationServices
import ServiceManagement

final class Dragger {
    static let shared = Dragger()

    var key: CGEventFlags = .maskCommand
    var moveEnabled = true
    var resizeEnabled = true
    var ignoredApps: Set<String> = [] // bundle ids
    var paused = false { didSet { hoverSettingsChanged() } } // not saved, Heft always starts active
    var hoverKey: CGEventFlags? { didSet { hoverSettingsChanged() } } // moving without clicking, nil = off

    private var tap: CFMachPort?
    private var keyTap: CFMachPort?
    private var flagsTap: CFMachPort?
    private var moveTap: CFMachPort?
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
            return Unmanaged.passUnretained(event)
        }
        keyTap = extraTap(.keyDown) { _, type, event, _ in
            Dragger.shared.handleKey(type, event) ? Unmanaged.passUnretained(event) : nil
        }
        flagsTap = extraTap(.flagsChanged, hoverCallback)
        moveTap = extraTap(.mouseMoved, hoverCallback)
        updateTaps()
    }

    private func extraTap(_ type: CGEventType, _ callback: @escaping CGEventTapCallBack) -> CFMachPort? {
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << CGEventMask(type.rawValue),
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
        for (tap, wanted) in [(keyTap, window != nil || hovering), (moveTap, hovering), (flagsTap, hoverKey != nil && !paused)] {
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
            if !resizing { focus(found) }

        case .holding:
            guard let window = window, !cancelled else { return }
            if wantsResize != resizing && canResize {
                // shift pressed or released on the way, continue from the current frame
                queue.sync {}
                frameStart = frame(of: window) ?? frameStart
                mouseStart = point
                resizing = wantsResize
                if resizing {
                    didResize = true
                    pickEdges(at: point, in: frameStart)
                } else {
                    focus(window)
                }
            } else if type == .mouseMoved {
                update(window, to: point)
            }

        case .blocked:
            break
        }
    }

    private func endHover(_ next: Hover) {
        if hover == .holding {
            if didResize, let job = lastJob { schedule(job) }
            window = nil
        }
        hover = next
    }

    private func hoverSettingsChanged() {
        if hover != .idle { endHover(.idle) }
        updateTaps()
    }

    private func hold(_ found: AXUIElement, _ startFrame: CGRect, at point: CGPoint, resize: Bool) {
        window = found
        frameStart = startFrame
        originFrame = startFrame
        mouseStart = point
        moved = false
        cancelled = false
        resizing = resize
        didResize = resize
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
            if !moved && !resizing { focus(window) }
            moved = true
            update(window, to: event.location)
            return false

        case .leftMouseUp, .rightMouseUp:
            guard window != nil else { return true }
            window = nil
            if moved {
                // changing size with delay: so we even up window at the end 
                if resizing, let job = lastJob { schedule(job) }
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

// everything the user can change, saved between launches
final class Settings {
    static let shared = Settings()

    // the index is what gets saved, so add new ones at the end
    let keys: [(name: String, flag: CGEventFlags)] = [
        ("⌘ Command", .maskCommand),
        ("⌥ Option", .maskAlternate),
        ("⌃ Control", .maskControl),
        ("⌥⌘ Option + Command", [.maskAlternate, .maskCommand]),
        ("⌃⌘ Control + Command", [.maskControl, .maskCommand]),
        ("⌃⌥ Control + Option", [.maskControl, .maskAlternate]),
    ]
    private let defaults = UserDefaults.standard

    private init() {
        defaults.register(defaults: ["move": true, "resize": true, "showIcon": true])
    }

    var keyIndex: Int {
        get {
            let saved = defaults.integer(forKey: "key")
            return keys.indices.contains(saved) ? saved : 0
        }
        set { defaults.set(newValue, forKey: "key"); apply() }
    }
    // moving without clicking: 0 = off, otherwise index in keys
    // single keys are not allowed, windows would run away on every shortcut
    let hoverChoices = [0, 3, 4, 5]
    var hoverIndex: Int {
        get {
            let saved = defaults.integer(forKey: "hoverKey")
            return hoverChoices.contains(saved) ? saved : 0
        }
        set { defaults.set(newValue, forKey: "hoverKey"); apply() }
    }
    var move: Bool {
        get { defaults.bool(forKey: "move") }
        set { defaults.set(newValue, forKey: "move"); apply() }
    }
    var resize: Bool {
        get { defaults.bool(forKey: "resize") }
        set { defaults.set(newValue, forKey: "resize"); apply() }
    }
    var showIcon: Bool {
        get { defaults.bool(forKey: "showIcon") }
        set { defaults.set(newValue, forKey: "showIcon") }
    }
    // bundle ids of apps we leave alone
    var ignoredApps: [String] {
        get { defaults.stringArray(forKey: "ignoredApps") ?? [] }
        set { defaults.set(newValue, forKey: "ignoredApps"); apply() }
    }

    func apply() {
        Dragger.shared.key = keys[keyIndex].flag
        Dragger.shared.hoverKey = hoverIndex == 0 ? nil : keys[hoverIndex].flag
        Dragger.shared.moveEnabled = move
        Dragger.shared.resizeEnabled = resize
        Dragger.shared.ignoredApps = Set(ignoredApps)
    }
}

// settings window
final class SettingsWindow: NSObject, NSWindowDelegate, NSMenuDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let keyPopup = NSPopUpButton()
    private let hoverPopup = NSPopUpButton()
    private let hoverHint = NSTextField(labelWithString: "Hold the keys and move the cursor, add ⇧ to resize")
    private let moveBox = NSButton(checkboxWithTitle: "Move windows with left drag", target: nil, action: nil)
    private let resizeBox = NSButton(checkboxWithTitle: "Resize windows with right drag", target: nil, action: nil)
    private let loginBox = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let iconBox = NSButton(checkboxWithTitle: "Show icon in the menu bar", target: nil, action: nil)
    private let iconHint = NSTextField(labelWithString: "Without it, open Heft again to see this window")
    var iconChanged: () -> Void = {}
    private let appTable = NSTableView()
    private let addButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let removeButton = NSButton(title: "Remove", target: nil, action: nil)
    private let accessLabel = NSTextField(labelWithString: "")
    private let accessButton = NSButton(title: "Open System Settings…", target: nil, action: nil)

    private lazy var window: NSWindow = {
        keyPopup.addItems(withTitles: Settings.shared.keys.map { $0.name })
        hoverPopup.addItems(withTitles: Settings.shared.hoverChoices.map { $0 == 0 ? "Off" : Settings.shared.keys[$0].name })
        let actions: [(NSControl, Selector)] = [
            (keyPopup, #selector(keyChanged)), (moveBox, #selector(moveChanged)),
            (resizeBox, #selector(resizeChanged)), (loginBox, #selector(loginChanged)),
            (iconBox, #selector(iconToggled)), (hoverPopup, #selector(hoverChanged)),
            (accessButton, #selector(openAccessibility)), (removeButton, #selector(removeApp)),
        ]
        for (control, action) in actions {
            control.target = self
            control.action = action
        }

        let icon = withHint(iconBox, iconHint)
        let hover = withHint(hoverPopup, hoverHint)

        let access = NSStackView(views: [accessLabel, accessButton])
        var rows: [[NSView]] = [
            [NSTextField(labelWithString: "Modifier key:"), keyPopup],
            [NSTextField(labelWithString: "Mouse:"), moveBox],
            [NSGridCell.emptyContentView, resizeBox],
            [NSTextField(labelWithString: "Without clicking:"), hover],
            [NSTextField(labelWithString: "Ignored apps:"), appList()],
        ]
        let listRow = rows.count - 1
        rows.append([NSTextField(labelWithString: "Menu bar:"), icon])
        if #available(macOS 13, *) { rows.append([NSTextField(labelWithString: "Startup:"), loginBox]) }
        rows.append([NSTextField(labelWithString: "Accessibility:"), access])

        let grid = NSGridView(views: rows)
        grid.rowSpacing = 12
        grid.columnSpacing = 10
        grid.rowAlignment = .firstBaseline
        grid.column(at: 0).xPlacement = .trailing
        grid.row(at: listRow).rowAlignment = .none
        grid.row(at: listRow).yPlacement = .top
        grid.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(grid)
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            grid.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -24),
            grid.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 32),
            grid.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -32),
        ])

        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = "Heft Settings"
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.delegate = self
        refresh()
        window.setContentSize(content.fittingSize)
        window.center()
        return window
    }()

    private func withHint(_ control: NSView, _ hint: NSTextField) -> NSView {
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [control, hint])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        return stack
    }

    private func appList() -> NSView {
        appTable.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("app")))
        appTable.headerView = nil
        appTable.rowHeight = 24
        appTable.allowsMultipleSelection = true
        appTable.dataSource = self
        appTable.delegate = self

        let scroll = NSScrollView()
        scroll.documentView = appTable
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.widthAnchor.constraint(equalToConstant: 260).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true

        addButton.addItem(withTitle: "Add")
        addButton.menu?.delegate = self

        let list = NSStackView(views: [scroll, NSStackView(views: [addButton, removeButton])])
        list.orientation = .vertical
        list.alignment = .leading
        return list
    }

    // running apps first, everything else can be picked from the disk
    func menuNeedsUpdate(_ menu: NSMenu) {
        // the first item is the button's own title
        while menu.items.count > 1 { menu.removeItem(at: 1) }
        let ignored = Settings.shared.ignoredApps
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .filter { $0.bundleIdentifier.map { !ignored.contains($0) } ?? false }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
        for app in running {
            let item = NSMenuItem(title: app.localizedName ?? app.bundleIdentifier!, action: #selector(addRunningApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app.bundleIdentifier
            item.image = app.icon.map(smallIcon)
            menu.addItem(item)
        }
        if !running.isEmpty { menu.addItem(.separator()) }
        let other = NSMenuItem(title: "Other…", action: #selector(addOtherApp), keyEquivalent: "")
        other.target = self
        menu.addItem(other)
    }

    private func smallIcon(_ image: NSImage) -> NSImage {
        let icon = image.copy() as! NSImage
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    @objc private func addRunningApp(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { ignore([id]) }
    }

    @objc private func addOtherApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedFileTypes = ["app"]
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.beginSheetModal(for: window) { response in
            if response == .OK { self.ignore(panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }) }
        }
    }

    private func ignore(_ ids: [String]) {
        for id in ids where !Settings.shared.ignoredApps.contains(id) { Settings.shared.ignoredApps.append(id) }
        refresh()
    }

    @objc private func removeApp() {
        let selected = appTable.selectedRowIndexes
        Settings.shared.ignoredApps = Settings.shared.ignoredApps.enumerated()
            .filter { !selected.contains($0.offset) }.map { $0.element }
        appTable.deselectAll(nil)
        refresh()
    }

    func numberOfRows(in tableView: NSTableView) -> Int { Settings.shared.ignoredApps.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = Settings.shared.ignoredApps[row]
        let label = NSTextField(labelWithString: id) // uninstalled apps show only their id
        label.lineBreakMode = .byTruncatingTail
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return label }
        let name = FileManager.default.displayName(atPath: url.path)
        label.stringValue = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        let icon = NSImageView(image: smallIcon(NSWorkspace.shared.icon(forFile: url.path)))
        return NSStackView(views: [icon, label])
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        removeButton.isEnabled = !appTable.selectedRowIndexes.isEmpty
    }

    func show() {
        refresh()
        // behave like a regular app (Dock, ⌘Tab) as long as the window is open
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func refresh() {
        keyPopup.selectItem(at: Settings.shared.keyIndex)
        hoverPopup.selectItem(at: Settings.shared.hoverChoices.firstIndex(of: Settings.shared.hoverIndex) ?? 0)
        moveBox.state = Settings.shared.move ? .on : .off
        resizeBox.state = Settings.shared.resize ? .on : .off
        iconBox.state = Settings.shared.showIcon ? .on : .off
        appTable.reloadData()
        removeButton.isEnabled = !appTable.selectedRowIndexes.isEmpty
        if #available(macOS 13, *) { loginBox.state = SMAppService.mainApp.status == .enabled ? .on : .off }
        let trusted = AXIsProcessTrusted()
        accessLabel.stringValue = trusted ? "Granted" : "Not granted"
        accessLabel.textColor = trusted ? .secondaryLabelColor : .systemRed
        accessButton.isHidden = trusted
    }

    // the login item and permission can be changed in System Settings in the meantime
    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    func windowWillClose(_ notification: Notification) { NSApp.setActivationPolicy(.accessory) }

    @objc private func keyChanged() { Settings.shared.keyIndex = keyPopup.indexOfSelectedItem }
    @objc private func hoverChanged() { Settings.shared.hoverIndex = Settings.shared.hoverChoices[hoverPopup.indexOfSelectedItem] }
    @objc private func moveChanged() { Settings.shared.move = moveBox.state == .on }
    @objc private func resizeChanged() { Settings.shared.resize = resizeBox.state == .on }

    @objc private func iconToggled() {
        Settings.shared.showIcon = iconBox.state == .on
        iconChanged()
    }

    @objc private func loginChanged() {
        guard #available(macOS 13, *) else { return }
        let service = SMAppService.mainApp
        do {
            if loginBox.state == .on { try service.register() } else { try service.unregister() }
        } catch {
            // waiting for approval is handled below
            if service.status != .requiresApproval { NSAlert(error: error).runModal() }
        }
        if loginBox.state == .on && service.status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
        refresh()
    }

    @objc private func openAccessibility() {
        let url = "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
        NSWorkspace.shared.open(URL(string: url)!)
    }
}

// icon in the menu 
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let keyItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
    private let settingsWindow = SettingsWindow()

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.addItem(keyItem)
        menu.addItem(.separator())
        pauseItem.target = self
        menu.addItem(pauseItem)
        menu.addItem(settingsItem())
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.image = NSImage(systemSymbolName: "macwindow", accessibilityDescription: "Heft")
        NSApp.mainMenu = mainMenu()
        Settings.shared.apply()
        settingsWindow.iconChanged = { [weak self] in self?.updateIcon() }
        updateIcon()

        // system request for accessability priveleages
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            if AXIsProcessTrusted() && Dragger.shared.start() {
                timer.invalidate()
                self.settingsWindow.refresh()
            }
        }
    }

    // opening Heft again (Finder, Spotlight, Dock) shows the settings
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    private func settingsItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        item.target = self
        return item
    }

    // visible only when the settings window is open, gives us ⌘W, ⌘M and ⌘Q
    private func mainMenu() -> NSMenu {
        let appMenu = NSMenu()
        appMenu.addItem(settingsItem())
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit Heft", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))

        let main = NSMenu()
        for submenu in [appMenu, windowMenu] {
            let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            item.submenu = submenu
            main.addItem(item)
        }
        return main
    }

    @objc private func openSettings() { settingsWindow.show() }

    // no action = grayed out, just shows the current key
    func menuNeedsUpdate(_ menu: NSMenu) {
        keyItem.title = "Modifier: " + Settings.shared.keys[Settings.shared.keyIndex].name
    }

    @objc private func togglePause() { setPaused(!Dragger.shared.paused) }

    private func setPaused(_ paused: Bool) {
        Dragger.shared.paused = paused
        pauseItem.title = paused ? "Resume" : "Pause"
        statusItem.button?.appearsDisabled = paused
    }

    private func updateIcon() {
        statusItem.isVisible = Settings.shared.showIcon
        // without the icon there is no way to resume
        if !Settings.shared.showIcon { setPaused(false) }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
