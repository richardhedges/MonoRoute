import AppKit

@MainActor
final class OutputDevicePickerController: NSViewController {
    private final class DeviceButton: NSButton {
        var deviceUID: String?
        var isSelectedDevice = false {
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
            if isSelectedDevice {
                fill = .controlAccentColor.withAlphaComponent(
                    isHovering ? 0.21 : 0.16)
            } else if isHovering {
                fill = .controlAccentColor.withAlphaComponent(0.10)
            } else {
                fill = .clear
            }
            layer?.backgroundColor = fill.cgColor
            layer?.borderWidth = isSelectedDevice ? 1 : 0
            layer?.borderColor = NSColor.controlAccentColor
                .withAlphaComponent(0.34).cgColor
        }
    }

    private let devices: [AudioDeviceInfo]
    private let selectedDeviceUID: String?
    private let onSelection: (String?) -> Void

    init(
        devices: [AudioDeviceInfo],
        selectedDeviceUID: String?,
        onSelection: @escaping (String?) -> Void
    ) {
        self.devices = devices
        self.selectedDeviceUID = selectedDeviceUID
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
        content.spacing = 7
        content.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(content)

        let heading = NSTextField(labelWithString: "OUTPUT DEVICE")
        heading.font = .systemFont(ofSize: 10, weight: .semibold)
        heading.textColor = .secondaryLabelColor
        content.addArrangedSubview(heading)

        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.spacing = 3
        let defaultRow = makeDeviceRow(
            name: "System Default",
            detail: "Follow the macOS default output",
            uid: nil,
            symbolName: "macbook.and.iphone")
        rows.addArrangedSubview(defaultRow)
        defaultRow.widthAnchor.constraint(
            equalTo: rows.widthAnchor).isActive = true

        for device in devices {
            let deviceRow = makeDeviceRow(
                name: device.name,
                detail: "\(device.outputChannels) ch · " +
                    "\(Int(device.sampleRate)) Hz",
                uid: device.uid,
                symbolName: Self.symbolName(for: device.name))
            rows.addArrangedSubview(deviceRow)
            deviceRow.widthAnchor.constraint(
                equalTo: rows.widthAnchor).isActive = true
        }

        let list: NSView
        if devices.count > 6 {
            let scroll = NSScrollView()
            scroll.drawsBackground = false
            scroll.borderType = .noBorder
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true

            let document = FlippedDeviceListView()
            let rowCount = devices.count + 1
            let documentHeight =
                CGFloat(rowCount * 46 + max(0, rowCount - 1) * 3)
            document.frame = NSRect(
                x: 0, y: 0, width: 280, height: documentHeight)
            document.autoresizingMask = [.width]
            rows.translatesAutoresizingMaskIntoConstraints = false
            document.addSubview(rows)
            scroll.documentView = document
            NSLayoutConstraint.activate([
                rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
                rows.widthAnchor.constraint(equalToConstant: 280),
                rows.topAnchor.constraint(equalTo: document.topAnchor),
                rows.bottomAnchor.constraint(equalTo: document.bottomAnchor)
            ])
            scroll.heightAnchor.constraint(equalToConstant: 330).isActive = true
            DispatchQueue.main.async {
                scroll.contentView.scroll(to: .zero)
                scroll.reflectScrolledClipView(scroll.contentView)
            }
            list = scroll
        } else {
            list = rows
        }
        content.addArrangedSubview(list)
        list.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true

        NSLayoutConstraint.activate([
            content.widthAnchor.constraint(equalToConstant: 280),
            content.leadingAnchor.constraint(
                equalTo: effect.leadingAnchor, constant: 10),
            content.trailingAnchor.constraint(
                equalTo: effect.trailingAnchor, constant: -10),
            content.topAnchor.constraint(
                equalTo: effect.topAnchor, constant: 11),
            content.bottomAnchor.constraint(
                equalTo: effect.bottomAnchor, constant: -10)
        ])

        let visibleRows = min(7, devices.count + 1)
        preferredContentSize = NSSize(
            width: 300,
            height: 39 + CGFloat(visibleRows * 49))
    }

    private func makeDeviceRow(
        name: String,
        detail: String,
        uid: String?,
        symbolName: String
    ) -> NSButton {
        let selected = uid == selectedDeviceUID
        let button = DeviceButton()
        button.deviceUID = uid
        button.title = ""
        button.isBordered = false
        button.target = self
        button.action = #selector(selectDevice(_:))
        button.wantsLayer = true
        button.layer?.cornerRadius = 8
        button.layer?.masksToBounds = true
        button.isSelectedDevice = selected
        button.toolTip = "Route this app to \(name)"

        let stateImage = NSImageView(image: symbol(
            selected ? "checkmark.circle.fill" : "circle",
            description: selected ? "Selected" : "Not selected"))
        stateImage.contentTintColor = selected
            ? .controlAccentColor
            : .tertiaryLabelColor

        let deviceImage = NSImageView(image: symbol(
            symbolName, description: name))
        deviceImage.contentTintColor = selected
            ? .controlAccentColor
            : .secondaryLabelColor

        let title = NSTextField(labelWithString: name)
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.textColor = .labelColor
        title.lineBreakMode = .byTruncatingTail

        let subtitle = NSTextField(labelWithString: detail)
        subtitle.font = .systemFont(ofSize: 9.5)
        subtitle.textColor = .tertiaryLabelColor
        subtitle.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [title, subtitle])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)

        let row = NSStackView(
            views: [stateImage, deviceImage, labels])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(row)

        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 46),
            stateImage.widthAnchor.constraint(equalToConstant: 15),
            stateImage.heightAnchor.constraint(equalToConstant: 15),
            deviceImage.widthAnchor.constraint(equalToConstant: 21),
            deviceImage.heightAnchor.constraint(equalToConstant: 21),
            row.leadingAnchor.constraint(
                equalTo: button.leadingAnchor, constant: 9),
            row.trailingAnchor.constraint(
                lessThanOrEqualTo: button.trailingAnchor, constant: -9),
            row.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        return button
    }

    @objc private func selectDevice(_ sender: DeviceButton) {
        onSelection(sender.deviceUID)
    }

    static func symbolName(for deviceName: String) -> String {
        let name = deviceName.lowercased()
        if name.contains("airpod") || name.contains("headphone") ||
            name.contains("headset") || name.contains("wh-") {
            return "headphones"
        }
        if name.contains("display") || name.contains("monitor") ||
            name.contains("hdmi") || name.contains("tv") {
            return "display"
        }
        if name.contains("blackhole") || name.contains("virtual") ||
            name.contains("sink") {
            return "waveform.circle"
        }
        if name.contains("macbook") || name.contains("built-in") {
            return "laptopcomputer"
        }
        if name.contains("goxlr") || name.contains("mixer") {
            return "slider.horizontal.3"
        }
        return "speaker.wave.2.fill"
    }

    private func symbol(_ name: String, description: String) -> NSImage {
        NSImage(
            systemSymbolName: name,
            accessibilityDescription: description) ?? NSImage()
    }
}

private final class FlippedDeviceListView: NSView {
    override var isFlipped: Bool { true }
}
