import AppKit

// behave like a regular app (Dock, ⌘Tab) as long as any window is open
extension NSApplication {
    func showInDock() { setActivationPolicy(.regular) }

    func hideFromDock(closing window: NSWindow) {
        let others = windows.filter { $0 != window && $0.styleMask.contains(.titled) && ($0.isVisible || $0.isMiniaturized) }
        if others.isEmpty { setActivationPolicy(.accessory) }
    }
}

// icon in the menu 
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let keyItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    private let pauseItem = NSMenuItem(title: "Pause", action: #selector(togglePause), keyEquivalent: "")
    private let settingsWindow = SettingsWindow()
    private let welcomeWindow = WelcomeWindow()

    func applicationDidFinishLaunching(_ notification: Notification) {
        menu.addItem(keyItem)
        menu.addItem(.separator())
        pauseItem.target = self
        pauseItem.toolTip = "Turns Heft off until you resume it"
        menu.addItem(pauseItem)
        menu.addItem(settingsItem())
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        menu.delegate = self
        statusItem.menu = menu
        statusItem.button?.image = menuBarIcon()
        NSApp.mainMenu = mainMenu()
        Settings.shared.apply()
        settingsWindow.iconChanged = { [weak self] in self?.updateIcon() }
        updateIcon()
        settingsWindow.showWelcome = { [weak self] in self?.welcomeWindow.show() }
        welcomeWindow.closed = { Settings.shared.welcomed = true }
        Dragger.shared.dragged = { [weak self] in self?.welcomeWindow.dragged(resized: $0, withoutClicking: $1) }

        // system request for accessability priveleages
        // the welcome window asks for it by itself
        if Settings.shared.welcomed {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        } else {
            welcomeWindow.show()
        }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { timer in
            if AXIsProcessTrusted() && Dragger.shared.start() {
                timer.invalidate()
                self.settingsWindow.refresh()
                self.welcomeWindow.accessGranted()
            }
        }
    }

    // opening Heft again (Finder, Spotlight, Dock) shows the settings
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settingsWindow.show()
        return false
    }

    // same arrow as in the app icon, macOS picks the color
    private func menuBarIcon() -> NSImage {
        let arrow = ["XXXXX....", "XXXX.....", "XXX......", "XX.X.....", "X...X...X",
                     ".....X.XX", "......XXX", ".....XXXX", "....XXXXX"]
        let pixel: CGFloat = 1.5
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            NSColor.black.setFill()
            for (y, row) in arrow.enumerated() {
                for (x, char) in row.enumerated() where char == "X" {
                    NSRect(x: 2 + CGFloat(x) * pixel, y: 2 + CGFloat(y) * pixel, width: pixel, height: pixel).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Heft"
        return image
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
