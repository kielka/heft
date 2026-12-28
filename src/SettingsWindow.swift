import AppKit
import UniformTypeIdentifiers

// settings window
final class SettingsWindow: NSObject, NSWindowDelegate, NSMenuDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let keyPopup = NSPopUpButton()
    private let hoverPopup = NSPopUpButton()
    private let numpadPopup = NSPopUpButton()
    private let moveBox = NSButton(checkboxWithTitle: "Move windows with left drag", target: nil, action: nil)
    private let resizeBox = NSButton(checkboxWithTitle: "Resize windows with right drag", target: nil, action: nil)
    private let loginBox = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let iconBox = NSButton(checkboxWithTitle: "Show icon in the menu bar", target: nil, action: nil)
    private let iconHint = NSTextField(labelWithString: "Without it, open Heft again to see this window")
    var iconChanged: () -> Void = {}
    var showWelcome: () -> Void = {}
    private let welcomeButton = NSButton(title: "Show Welcome Guide", target: nil, action: nil)
    private let appTable = NSTableView()
    private let addButton = NSPopUpButton(frame: .zero, pullsDown: true)
    private let removeButton = NSButton(title: "Remove", target: nil, action: nil)
    private let accessLabel = NSTextField(labelWithString: "")
    private let accessButton = NSButton(title: "Open System Settings…", target: nil, action: nil)

    private lazy var window: NSWindow = {
        keyPopup.addItems(withTitles: Settings.shared.keys.map { $0.name })
        for popup in [hoverPopup, numpadPopup] {
            popup.addItems(withTitles: Settings.shared.hoverChoices.map { $0 == 0 ? "Off" : Settings.shared.keys[$0].name })
        }
        let actions: [(NSControl, Selector)] = [
            (keyPopup, #selector(keyChanged)), (moveBox, #selector(moveChanged)),
            (resizeBox, #selector(resizeChanged)), (loginBox, #selector(loginChanged)),
            (iconBox, #selector(iconToggled)), (hoverPopup, #selector(hoverChanged)),
            (numpadPopup, #selector(numpadChanged)),
            (accessButton, #selector(openAccessibility)), (removeButton, #selector(removeApp)),
            (welcomeButton, #selector(welcomeClicked)),
        ]
        for (control, action) in actions {
            control.target = self
            control.action = action
        }

        let key = withInfo(keyPopup, """
            Hold this key and drag anywhere inside a window.

            If it gets in the way of shortcuts in other apps, pick a combination like ⌥⌘.
            """)
        let move = withInfo(moveBox, """
            Hold the modifier key, press the left button anywhere in a window and drag. The window comes to the front.

            Press Esc while dragging to put it back.
            """)
        let resize = withInfo(resizeBox, """
            Hold the modifier key, press the right button (two fingers on a trackpad) and drag. The corner or edge closest to the cursor moves.

            Press Esc while dragging to undo.
            """)
        let hover = withInfo(hoverPopup, """
            Hold these keys and just move the cursor, the window under it follows. Great on a trackpad.

            Scroll up and down to change the height, left and right to change the width. With a mouse wheel, hold ⇧ for the width.

            You can also move the cursor with ⇧ to resize the window from the nearest corner.

            Let go of the keys to stop, or press Esc to put the window back. Any other key also stops it, so your shortcuts keep working.
            """)
        let numpad = withInfo(numpadPopup, """
            Hold these keys and press a number on the numpad to move the active window. 8 is up, 2 is down, 4 is left, 6 is right, and 7, 9, 1, 3 go diagonally.

            One press is a small step. Hold the number to keep moving, it speeds up.

            Only for keyboards with a numpad, the numbers above the letters don't count.
            """)
        let icon = NSStackView(views: [withInfo(iconBox, """
            The icon gives you quick access to Pause and Settings.

            Heft works the same without it. To see this window again, open Heft from Applications or Spotlight.
            """), iconHint])
        icon.orientation = .vertical
        icon.alignment = .leading
        icon.spacing = 4
        iconHint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        iconHint.textColor = .secondaryLabelColor
        let login = withInfo(loginBox, "Heft starts by itself when you log in to your Mac.")
        let access = NSStackView(views: [accessLabel, accessButton, InfoButton("""
            macOS asks for your permission before an app can move windows of other apps. Without it Heft can't do anything.

            Nothing is collected or sent anywhere.
            """)])
        var rows: [[NSView]] = [
            [NSTextField(labelWithString: "Modifier key:"), key],
            [NSTextField(labelWithString: "Mouse:"), move],
            [NSGridCell.emptyContentView, resize],
            [NSTextField(labelWithString: "Without clicking:"), hover],
            [NSTextField(labelWithString: "Numpad:"), numpad],
            [NSTextField(labelWithString: "Ignored apps:"), appList()],
        ]
        let listRow = rows.count - 1
        rows.append([NSTextField(labelWithString: "Menu bar:"), icon])
        if #available(macOS 13, *) { rows.append([NSTextField(labelWithString: "Startup:"), login]) }
        rows.append([NSTextField(labelWithString: "Accessibility:"), access])
        rows.append([NSTextField(labelWithString: "Help:"), welcomeButton])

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

    private func withInfo(_ control: NSView, _ text: String) -> NSStackView {
        NSStackView(views: [control, InfoButton(text)])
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

        let list = NSStackView(views: [scroll, NSStackView(views: [addButton, removeButton, InfoButton("""
            Heft does nothing in windows of these apps.

            Useful for games, or design apps that have their own use for ⌘ + drag.
            """)])])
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
        panel.allowedContentTypes = [.application]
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
        NSApp.showInDock()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func refresh() {
        keyPopup.selectItem(at: Settings.shared.keyIndex)
        hoverPopup.selectItem(at: Settings.shared.hoverChoices.firstIndex(of: Settings.shared.hoverIndex) ?? 0)
        numpadPopup.selectItem(at: Settings.shared.hoverChoices.firstIndex(of: Settings.shared.numpadIndex) ?? 0)
        moveBox.state = Settings.shared.move ? .on : .off
        resizeBox.state = Settings.shared.resize ? .on : .off
        iconBox.state = Settings.shared.showIcon ? .on : .off
        appTable.reloadData()
        removeButton.isEnabled = !appTable.selectedRowIndexes.isEmpty
        loginBox.state = Settings.shared.launchAtLogin ? .on : .off
        let trusted = AXIsProcessTrusted()
        accessLabel.stringValue = trusted ? "Granted" : "Not granted"
        accessLabel.textColor = trusted ? .secondaryLabelColor : .systemRed
        accessButton.isHidden = trusted
    }

    // the login item and permission can be changed in System Settings in the meantime
    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    func windowWillClose(_ notification: Notification) { NSApp.hideFromDock(closing: window) }

    @objc private func welcomeClicked() { showWelcome() }
    @objc private func keyChanged() { Settings.shared.keyIndex = keyPopup.indexOfSelectedItem }
    @objc private func hoverChanged() { Settings.shared.hoverIndex = Settings.shared.hoverChoices[hoverPopup.indexOfSelectedItem] }
    @objc private func numpadChanged() { Settings.shared.numpadIndex = Settings.shared.hoverChoices[numpadPopup.indexOfSelectedItem] }
    @objc private func moveChanged() { Settings.shared.move = moveBox.state == .on }
    @objc private func resizeChanged() { Settings.shared.resize = resizeBox.state == .on }

    @objc private func iconToggled() {
        Settings.shared.showIcon = iconBox.state == .on
        iconChanged()
    }

    @objc private func loginChanged() {
        Settings.shared.launchAtLogin = loginBox.state == .on
        refresh()
    }

    @objc private func openAccessibility() {
        Settings.openAccessibility()
    }
}
