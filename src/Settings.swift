import AppKit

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
