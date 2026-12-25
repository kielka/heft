import AppKit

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
        pauseItem.toolTip = "Turns Heft off until you resume it"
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
