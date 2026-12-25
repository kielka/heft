import AppKit

// shown on the first launch, teaches how to use Heft by trying it
final class WelcomeWindow: NSObject, NSWindowDelegate {
    private final class Step {
        let icon = NSImageView()
        let title = NSTextField(labelWithString: "")
        let info = NSTextField(wrappingLabelWithString: "")
        let number: Int
        var done = false { didSet { update() } }

        init(_ number: Int) {
            self.number = number
            title.font = .systemFont(ofSize: 14, weight: .semibold)
            info.textColor = .secondaryLabelColor
            info.isSelectable = false
            info.preferredMaxLayoutWidth = 350
            icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 22, weight: .regular)
            update()
        }

        private func update() {
            icon.image = NSImage(systemSymbolName: done ? "checkmark.circle.fill" : "\(number).circle",
                                 accessibilityDescription: done ? "Done" : "Step \(number)")
            icon.contentTintColor = done ? .systemGreen : .secondaryLabelColor
        }

        func row(_ extra: [NSView] = []) -> NSView {
            let text = NSStackView(views: [title, info] + extra)
            text.orientation = .vertical
            text.alignment = .leading
            text.spacing = 5
            if !extra.isEmpty { text.setCustomSpacing(10, after: info) }
            let row = NSStackView(views: [icon, text])
            row.alignment = .top
            row.spacing = 14
            icon.widthAnchor.constraint(equalToConstant: 28).isActive = true
            return row
        }
    }

    private let access = Step(1), move = Step(2), resize = Step(3), hover = Step(4), extras = Step(5)
    private let accessButton = NSButton(title: "Open System Settings…", target: nil, action: nil)
    private let loginBox = NSButton(checkboxWithTitle: "Launch at login", target: nil, action: nil)
    private let hoverPopup = NSPopUpButton()
    private let doneButton = NSButton(title: "Done", target: nil, action: nil)
    var closed: () -> Void = {}
    private var isOpen = false

    private lazy var window: NSWindow = {
        let actions: [(NSControl, Selector)] = [
            (accessButton, #selector(askForAccess)), (loginBox, #selector(loginChanged)),
            (hoverPopup, #selector(hoverChanged)), (doneButton, #selector(close)),
        ]
        for (control, action) in actions {
            control.target = self
            control.action = action
        }
        doneButton.keyEquivalent = "\r"
        hoverPopup.addItems(withTitles: Settings.shared.hoverChoices.map { $0 == 0 ? "Off" : Settings.shared.keys[$0].name })

        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.widthAnchor.constraint(equalToConstant: 72).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 72).isActive = true
        let title = NSTextField(labelWithString: "Welcome to Heft")
        title.font = .systemFont(ofSize: 24, weight: .bold)
        let subtitle = NSTextField(labelWithString: "Grab windows anywhere, not just by the title bar")
        subtitle.textColor = .secondaryLabelColor
        let heading = NSStackView(views: [title, subtitle])
        heading.orientation = .vertical
        heading.alignment = .leading
        heading.spacing = 4
        let header = NSStackView(views: [icon, heading])
        header.spacing = 14

        access.title.stringValue = "Allow Heft to move windows"
        access.info.stringValue = "macOS asks for your permission first. Turn on Heft in Accessibility, nothing is collected or sent anywhere."
        move.title.stringValue = "Move this window"
        resize.title.stringValue = "Now resize it"
        hover.title.stringValue = "On a MacBook? Try it without clicking"
        hover.info.stringValue = "Pick the keys, hold them and just move the cursor. Scroll with two fingers to change the size. Feels great on a trackpad!"
        extras.title.stringValue = "Make it yours"
        extras.info.stringValue = "You can change all of this later in the settings."
        var options: [NSView] = []
        if #available(macOS 13, *) { options.append(loginBox) }
        let keys = NSStackView(views: [NSTextField(labelWithString: "Keys to hold:"), hoverPopup])

        let steps = NSStackView(views: [header, access.row([accessButton]), move.row(), resize.row(), hover.row([keys]), extras.row(options)])
        steps.orientation = .vertical
        steps.alignment = .leading
        steps.spacing = 22
        steps.setCustomSpacing(26, after: header)

        let content = NSView()
        for view in [steps, doneButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            steps.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            steps.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 28),
            steps.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -28),
            doneButton.topAnchor.constraint(greaterThanOrEqualTo: steps.bottomAnchor, constant: 16),
            doneButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            doneButton.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
        ])

        // resizable, so there is something to try
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = "Welcome"
        window.contentView = content
        window.isReleasedWhenClosed = false
        window.delegate = self
        refresh()
        // leave some space, so it can also get smaller
        let size = content.fittingSize
        window.contentMinSize = size
        window.setContentSize(NSSize(width: size.width + 60, height: size.height + 40))
        window.center()
        return window
    }()

    func show() {
        isOpen = true
        move.done = false
        resize.done = false
        hover.done = false
        bringToFront()
    }

    func bringToFront() {
        refresh()
        NSApp.showInDock()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // permission has just been given
    func accessGranted() {
        if isOpen { bringToFront() }
    }

    // user moved or resized something with Heft
    func dragged(resized: Bool, withoutClicking: Bool) {
        let step = withoutClicking ? hover : (resized ? resize : move)
        step.done = true
    }

    func refresh() {
        let settings = Settings.shared
        let key = settings.keys[settings.keyIndex].name
        move.info.stringValue = "Hold \(key) and drag with the left button, anywhere inside this window."
        resize.info.stringValue = "Hold \(key) and drag with the right button (two fingers on a trackpad), close to a corner."
        access.done = AXIsProcessTrusted()
        accessButton.isEnabled = !access.done
        loginBox.state = settings.launchAtLogin ? .on : .off
        hoverPopup.selectItem(at: settings.hoverChoices.firstIndex(of: settings.hoverIndex) ?? 0)
    }

    func windowDidBecomeKey(_ notification: Notification) { refresh() }

    func windowWillClose(_ notification: Notification) {
        isOpen = false
        NSApp.hideFromDock(closing: window)
        closed()
    }

    @objc private func close() { window.close() }

    @objc private func askForAccess() {
        // this puts Heft on the list, otherwise it would have to be added by hand
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        Settings.openAccessibility()
    }

    @objc private func loginChanged() {
        Settings.shared.launchAtLogin = loginBox.state == .on
        refresh()
    }

    @objc private func hoverChanged() {
        Settings.shared.hoverIndex = Settings.shared.hoverChoices[hoverPopup.indexOfSelectedItem]
    }
}
