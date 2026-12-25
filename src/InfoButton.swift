import AppKit

// small (i) that explains a setting after a click
final class InfoButton: NSButton {
    private let text: String

    init(_ text: String) {
        self.text = text
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: "info.circle", accessibilityDescription: "More info")
        isBordered = false
        contentTintColor = .secondaryLabelColor
        toolTip = text
        target = self
        action = #selector(showInfo)
        setContentHuggingPriority(.required, for: .horizontal)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func makePopover() -> NSPopover {
        let label = NSTextField(wrappingLabelWithString: text)
        label.isSelectable = false
        label.preferredMaxLayoutWidth = 260
        label.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            label.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            label.widthAnchor.constraint(equalToConstant: 260),
        ])

        let popover = NSPopover()
        popover.contentViewController = NSViewController()
        popover.contentViewController?.view = content
        popover.contentSize = content.fittingSize
        popover.behavior = .transient // closes after a click anywhere else
        return popover
    }

    @objc private func showInfo() {
        makePopover().show(relativeTo: bounds, of: self, preferredEdge: .maxX)
    }
}
