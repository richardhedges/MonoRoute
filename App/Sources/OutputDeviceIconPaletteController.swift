import AppKit

@MainActor
final class OutputDeviceIconPaletteController: NSViewController {
    private final class ChoiceButton: NSButton {
        var chosenSymbolName: String?
        private var leadingIconView: NSImageView?
        var isSelectedChoice = false {
            didSet { updateAppearance() }
        }

        private var isHovering = false
        private var hoverTrackingArea: NSTrackingArea?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            if let hoverTrackingArea {
                removeTrackingArea(hoverTrackingArea)
            }
            let trackingArea = NSTrackingArea(
                rect: .zero,
                options: [
                    .mouseEnteredAndExited,
                    .activeAlways,
                    .inVisibleRect
                ],
                owner: self)
            addTrackingArea(trackingArea)
            hoverTrackingArea = trackingArea
        }

        override func mouseEntered(with event: NSEvent) {
            isHovering = true
            updateAppearance()
        }

        override func mouseExited(with event: NSEvent) {
            isHovering = false
            updateAppearance()
        }

        private func updateAppearance() {
            let fill: NSColor
            if isSelectedChoice {
                fill = .controlAccentColor.withAlphaComponent(
                    isHovering ? 0.24 : 0.18)
            } else if isHovering {
                fill = .controlAccentColor.withAlphaComponent(0.10)
            } else {
                fill = .clear
            }
            layer?.backgroundColor = fill.cgColor
            layer?.borderWidth = isSelectedChoice ? 1 : 0
            layer?.borderColor = NSColor.controlAccentColor
                .withAlphaComponent(0.38).cgColor
            contentTintColor = isSelectedChoice
                ? .controlAccentColor
                : .secondaryLabelColor
            leadingIconView?.contentTintColor = contentTintColor
        }

        func setLeadingIcon(_ image: NSImage) {
            let icon = NSImageView(image: image)
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.imageScaling = .scaleProportionallyDown
            addSubview(icon)
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(
                    equalTo: leadingAnchor, constant: 12),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 15),
                icon.heightAnchor.constraint(equalToConstant: 15)
            ])
            leadingIconView = icon
            updateAppearance()
        }
    }

    private let deviceName: String
    private let automaticSymbolName: String
    private let selectedSymbolName: String?
    private let onSelection: (String?) -> Void

    init(
        deviceName: String,
        automaticSymbolName: String,
        selectedSymbolName: String?,
        onSelection: @escaping (String?) -> Void
    ) {
        self.deviceName = deviceName
        self.automaticSymbolName = automaticSymbolName
        self.selectedSymbolName = selectedSymbolName
        self.onSelection = onSelection
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .withinWindow
        effect.state = .active
        view = effect

        let content = NSStackView()
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(content)

        let heading = NSTextField(labelWithString: "OUTPUT ICON")
        heading.font = .systemFont(ofSize: 10, weight: .semibold)
        heading.textColor = .secondaryLabelColor
        content.addArrangedSubview(heading)

        let device = NSTextField(labelWithString: deviceName)
        device.font = .systemFont(ofSize: 11, weight: .medium)
        device.textColor = .labelColor
        device.lineBreakMode = .byTruncatingTail
        content.addArrangedSubview(device)
        device.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        let automatic = makeChoiceButton(
            symbolName: automaticSymbolName,
            chosenSymbolName: nil,
            label: "Automatic",
            selected: selectedSymbolName == nil,
            showsTitle: true)
        content.addArrangedSubview(automatic)
        automatic.widthAnchor.constraint(
            equalTo: content.widthAnchor).isActive = true

        let grid = NSStackView()
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 5
        let columns = 5
        for start in stride(
            from: 0,
            to: OutputDeviceIconCatalog.presets.count,
            by: columns
        ) {
            let row = NSStackView()
            row.orientation = .horizontal
            row.alignment = .centerY
            row.distribution = .fillEqually
            row.spacing = 5
            for index in start..<min(
                start + columns,
                OutputDeviceIconCatalog.presets.count
            ) {
                let preset = OutputDeviceIconCatalog.presets[index]
                row.addArrangedSubview(makeChoiceButton(
                    symbolName: preset.symbolName,
                    chosenSymbolName: preset.symbolName,
                    label: preset.label,
                    selected: selectedSymbolName == preset.symbolName,
                    showsTitle: false))
            }
            while row.arrangedSubviews.count < columns {
                row.addArrangedSubview(NSView())
            }
            grid.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true
        }
        content.addArrangedSubview(grid)
        grid.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 215),
            content.leadingAnchor.constraint(
                equalTo: effect.leadingAnchor, constant: 11),
            content.trailingAnchor.constraint(
                equalTo: effect.trailingAnchor, constant: -11),
            content.topAnchor.constraint(
                equalTo: effect.topAnchor, constant: 11),
            content.bottomAnchor.constraint(
                equalTo: effect.bottomAnchor, constant: -11)
        ])

        preferredContentSize = NSSize(width: 237, height: 224)
    }

    private func makeChoiceButton(
        symbolName: String,
        chosenSymbolName: String?,
        label: String,
        selected: Bool,
        showsTitle: Bool
    ) -> ChoiceButton {
        let button = ChoiceButton()
        button.chosenSymbolName = chosenSymbolName
        button.title = showsTitle ? "Automatic" : ""
        button.font = .systemFont(ofSize: 11, weight: .medium)
        let icon = symbol(symbolName, description: label)
        if showsTitle {
            button.imagePosition = .noImage
            button.setLeadingIcon(icon)
        } else {
            button.image = icon
            button.imagePosition = .imageOnly
        }
        button.alignment = .center
        button.isBordered = false
        button.target = self
        button.action = #selector(selectIcon(_:))
        button.wantsLayer = true
        button.layer?.cornerRadius = 7
        button.layer?.masksToBounds = true
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.isSelectedChoice = selected
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
        return button
    }

    @objc private func selectIcon(_ sender: ChoiceButton) {
        onSelection(sender.chosenSymbolName)
    }

    private func symbol(_ name: String, description: String) -> NSImage {
        NSImage(
            systemSymbolName: name,
            accessibilityDescription: description) ?? NSImage()
    }
}
