import AppKit

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class OutputPickerButton: NSButton {
    var appIdentifier = ""
    var deviceUID: String?
}

private final class InputDeviceButton: NSButton {
    var deviceUID = ""
    weak var highlightView: NSView? {
        didSet { updateAppearance() }
    }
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
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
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
            fill = .controlAccentColor.withAlphaComponent(0.16)
        } else if isHovering {
            fill = .quaternaryLabelColor.withAlphaComponent(0.12)
        } else {
            fill = .clear
        }
        highlightView?.layer?.backgroundColor = fill.cgColor
        highlightView?.layer?.borderWidth = isSelectedDevice ? 1 : 0
        highlightView?.layer?.borderColor = NSColor.controlAccentColor
            .withAlphaComponent(0.34).cgColor
    }
}

@MainActor
final class MonoRoutePopoverController: NSViewController, NSPopoverDelegate {
    private let virtualMic: VirtualMicController
    private let routeManager: RouteManager
    private let loginItem: LoginItemController
    private let installErrorProvider: () -> String?

    var onInstallDriver: (() -> Void)?
    var onOpenLog: (() -> Void)?
    var onDismissPopover: (() -> Void)?
    var onQuit: (() -> Void)?

    private var contentStack: NSStackView!
    private var outputPickerPopover: NSPopover?
    private var outputPickerAppIdentifier: String?
    private var pickerClosuresKeepingParentOpen: Set<ObjectIdentifier> = []
    private var externalClickMonitor: Any?
    private var appOutputButtons: [OutputPickerButton] = []

    init(
        virtualMic: VirtualMicController,
        routeManager: RouteManager,
        loginItem: LoginItemController,
        installErrorProvider: @escaping () -> String?
    ) {
        self.virtualMic = virtualMic
        self.routeManager = routeManager
        self.loginItem = loginItem
        self.installErrorProvider = installErrorProvider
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

        contentStack = NSStackView()
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.distribution = .fill
        contentStack.spacing = 12
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(contentStack)

        NSLayoutConstraint.activate([
            contentStack.leadingAnchor.constraint(
                equalTo: effect.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(
                equalTo: effect.trailingAnchor, constant: -16),
            contentStack.topAnchor.constraint(
                equalTo: effect.topAnchor, constant: 14),
            contentStack.bottomAnchor.constraint(
                equalTo: effect.bottomAnchor, constant: -14)
        ])

        rebuild()
    }

    func refresh() {
        guard isViewLoaded else { return }
        rebuild()
    }

    private func rebuild() {
        appOutputButtons.removeAll()
        for arranged in contentStack.arrangedSubviews {
            contentStack.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }

        addFullWidth(makeHeader())
        addFullWidth(makeMicrophoneSection())
        if let installError = installErrorProvider() {
            let warning = makeLabel(
                installError,
                font: .systemFont(ofSize: 11),
                color: .systemRed)
            warning.maximumNumberOfLines = 2
            addFullWidth(warning)
        }
        addFullWidth(makeAppsHeader())
        addFullWidth(makeAppsList())

        if let message = loginItem.errorMessage ?? loginItem.statusMessage {
            let warning = makeLabel(
                message,
                font: .systemFont(ofSize: 11),
                color: .systemOrange)
            warning.maximumNumberOfLines = 2
            addFullWidth(warning)
        }

        let inputRows = max(
            1,
            min(4, CoreAudioService.inputDevices().count))
        let inputListHeight =
            CGFloat(inputRows * 48 + max(0, inputRows - 1) * 3)
        let appRows = max(1, routeManager.activeApps.count)
        let listHeight = min(286, max(58, CGFloat(appRows * 58)))
        preferredContentSize = NSSize(
            width: 470,
            height: min(640, 165 + inputListHeight + listHeight))
    }

    private func makeHeader() -> NSView {
        let icon = NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath)
        icon.size = NSSize(width: 36, height: 36)
        let iconView = NSImageView(image: icon)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 36),
            iconView.heightAnchor.constraint(equalToConstant: 36)
        ])

        let title = makeLabel(
            "MonoRoute",
            font: .systemFont(ofSize: 16, weight: .semibold))
        let status = makeLabel(
            virtualMicStatus,
            font: .systemFont(ofSize: 11),
            color: virtualMicStatusColor)
        status.lineBreakMode = .byTruncatingTail
        status.toolTip = virtualMicStatus

        let labels = NSStackView(views: [title, status])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1

        let spacer = makeFlexibleSpacer()

        let micSwitch = NSSwitch()
        micSwitch.controlSize = .small
        micSwitch.state = virtualMic.isEnabled ? .on : .off
        micSwitch.target = self
        micSwitch.action = #selector(toggleVirtualMic(_:))
        micSwitch.toolTip = "Turn MonoRoute Mic on or off"

        let settings = NSButton(
            image: symbol("gearshape.fill", description: "Settings"),
            target: self,
            action: #selector(showSettings(_:)))
        settings.isBordered = false
        settings.imagePosition = .imageOnly
        settings.contentTintColor = .secondaryLabelColor
        settings.toolTip = "MonoRoute settings"
        NSLayoutConstraint.activate([
            settings.widthAnchor.constraint(equalToConstant: 28),
            settings.heightAnchor.constraint(equalToConstant: 28)
        ])

        let row = NSStackView(
            views: [iconView, labels, spacer, micSwitch, settings])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 10
        return row
    }

    private func makeMicrophoneSection() -> NSView {
        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 9

        let heading = sectionLabel("VIRTUAL MICROPHONE")
        section.addArrangedSubview(heading)

        let inputs = CoreAudioService.inputDevices()
        let inputList = makeInputDeviceList(inputs)
        section.addArrangedSubview(inputList)
        inputList.widthAnchor.constraint(
            equalTo: section.widthAnchor).isActive = true

        let detail = makeLabel(
            microphoneDetail,
            font: .systemFont(ofSize: 11),
            color: .secondaryLabelColor)
        detail.maximumNumberOfLines = 2
        section.addArrangedSubview(detail)
        detail.widthAnchor.constraint(
            equalTo: section.widthAnchor, constant: -4).isActive = true

        return section
    }

    private func makeInputDeviceList(
        _ inputs: [AudioDeviceInfo]
    ) -> NSView {
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.distribution = .fill
        rows.spacing = 3

        if inputs.isEmpty {
            let empty = makeEmptyInputDeviceRow()
            rows.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
        } else {
            for input in inputs {
                let row = makeInputDeviceRow(input)
                rows.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }
        }

        guard inputs.count > 4 else {
            return rows
        }

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay

        let document = FlippedDocumentView()
        let rowCount = inputs.count
        let documentHeight =
            CGFloat(rowCount * 48 + max(0, rowCount - 1) * 3)
        document.frame = NSRect(
            x: 0,
            y: 0,
            width: 438,
            height: documentHeight)
        document.autoresizingMask = [.width]
        rows.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(rows)
        scroll.documentView = document
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            rows.widthAnchor.constraint(equalToConstant: 438),
            rows.topAnchor.constraint(equalTo: document.topAnchor),
            rows.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 201)
        ])
        DispatchQueue.main.async {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        return scroll
    }

    private func makeInputDeviceRow(_ input: AudioDeviceInfo) -> NSButton {
        let selected = input.uid == virtualMic.selectedInputUID
        let button = InputDeviceButton()
        button.deviceUID = input.uid
        button.title = ""
        button.isBordered = false
        button.target = self
        button.action = #selector(selectInput(_:))
        button.wantsLayer = true
        button.toolTip = selected
            ? "\(input.name) is the virtual microphone source"
            : "Use \(input.name) as the virtual microphone source"
        button.setAccessibilityLabel("Virtual microphone source: \(input.name)")
        button.setAccessibilityValue(selected ? "Selected" : "Not selected")

        let highlight = NSView()
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 9
        highlight.layer?.masksToBounds = true
        highlight.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(highlight)
        button.highlightView = highlight
        button.isSelectedDevice = selected

        let iconBackground = NSView()
        iconBackground.wantsLayer = true
        iconBackground.layer?.cornerRadius = 15
        iconBackground.layer?.backgroundColor = selected
            ? NSColor.controlAccentColor.cgColor
            : NSColor.quaternaryLabelColor.withAlphaComponent(0.14).cgColor
        NSLayoutConstraint.activate([
            iconBackground.widthAnchor.constraint(equalToConstant: 30),
            iconBackground.heightAnchor.constraint(equalToConstant: 30)
        ])

        let deviceIcon = NSImageView(image: symbol(
            inputDeviceSymbolName(for: input.name),
            description: input.name))
        deviceIcon.contentTintColor = selected
            ? .white
            : .secondaryLabelColor
        deviceIcon.translatesAutoresizingMaskIntoConstraints = false
        iconBackground.addSubview(deviceIcon)
        NSLayoutConstraint.activate([
            deviceIcon.widthAnchor.constraint(equalToConstant: 17),
            deviceIcon.heightAnchor.constraint(equalToConstant: 17),
            deviceIcon.centerXAnchor.constraint(equalTo: iconBackground.centerXAnchor),
            deviceIcon.centerYAnchor.constraint(equalTo: iconBackground.centerYAnchor)
        ])

        let title = makeLabel(
            input.name,
            font: .systemFont(ofSize: 13, weight: .medium))
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1

        let subtitle = makeLabel(
            inputDeviceDetail(input),
            font: .systemFont(ofSize: 10),
            color: .tertiaryLabelColor)
        subtitle.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [title, subtitle])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)

        let stateIcon = NSImageView(image: symbol(
            selected ? "checkmark.circle.fill" : "circle",
            description: selected ? "Selected" : "Not selected"))
        stateIcon.contentTintColor = selected
            ? .controlAccentColor
            : .tertiaryLabelColor
        NSLayoutConstraint.activate([
            stateIcon.widthAnchor.constraint(equalToConstant: 17),
            stateIcon.heightAnchor.constraint(equalToConstant: 17)
        ])

        let row = NSStackView(views: [
            iconBackground,
            labels,
            makeFlexibleSpacer(),
            stateIcon
        ])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 9
        row.translatesAutoresizingMaskIntoConstraints = false
        button.addSubview(row)

        NSLayoutConstraint.activate([
            button.heightAnchor.constraint(equalToConstant: 48),
            highlight.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            highlight.trailingAnchor.constraint(
                equalTo: button.trailingAnchor),
            highlight.topAnchor.constraint(equalTo: button.topAnchor),
            highlight.bottomAnchor.constraint(equalTo: button.bottomAnchor),
            row.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 7),
            row.trailingAnchor.constraint(
                equalTo: button.trailingAnchor,
                constant: -9),
            row.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        return button
    }

    private func makeEmptyInputDeviceRow() -> NSView {
        let icon = NSImageView(image: symbol(
            "mic.slash.fill",
            description: "No input devices"))
        icon.contentTintColor = .tertiaryLabelColor
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22)
        ])
        let label = makeLabel(
            "No input devices available",
            font: .systemFont(ofSize: 12, weight: .medium),
            color: .secondaryLabelColor)
        let row = NSStackView(views: [icon, label, makeFlexibleSpacer()])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 9
        row.edgeInsets = NSEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        row.heightAnchor.constraint(equalToConstant: 48).isActive = true
        return row
    }

    private func inputDeviceDetail(_ input: AudioDeviceInfo) -> String {
        let rate = input.sampleRate / 1_000
        let rateText = rate.rounded() == rate
            ? "\(Int(rate))"
            : String(format: "%.1f", rate)
        var details = "\(input.inputChannels) ch · \(rateText) kHz"
        if input.inputChannels > 1 {
            details += " · pair \(input.preferredInputChannels.left)/" +
                "\(input.preferredInputChannels.right)"
        }
        return details
    }

    private func inputDeviceSymbolName(for deviceName: String) -> String {
        let name = deviceName.lowercased()
        if name.contains("airpod") || name.contains("headphone") ||
            name.contains("headset") || name.contains("wh-") {
            return "headphones"
        }
        if name.contains("blackhole") || name.contains("virtual") ||
            name.contains("loopback") {
            return "waveform.circle"
        }
        if name.contains("goxlr") || name.contains("mixer") ||
            name.contains("aggregate") {
            return "slider.horizontal.3"
        }
        if name.contains("macbook") || name.contains("built-in") {
            return "laptopcomputer"
        }
        return "mic.fill"
    }

    private func makeAppsHeader() -> NSView {
        let title = sectionLabel("APPS")
        let count = makeLabel(
            "\(routeManager.activeApps.count) PLAYING",
            font: .systemFont(ofSize: 10, weight: .medium),
            color: .tertiaryLabelColor)
        let row = NSStackView(
            views: [title, makeFlexibleSpacer(), count])
        row.orientation = .horizontal
        row.alignment = .centerY
        return row
    }

    private func makeAppsList() -> NSView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.distribution = .fill
        stack.spacing = 5

        if routeManager.activeApps.isEmpty {
            let empty = makeEmptyAppsView()
            stack.addArrangedSubview(empty)
            empty.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        } else {
            for app in routeManager.activeApps {
                let row = makeAppRow(app)
                stack.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            }
        }

        guard routeManager.activeApps.count > 5 else {
            return stack
        }

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let document = FlippedDocumentView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        scroll.documentView = document

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])
        scroll.heightAnchor.constraint(
            equalToConstant: 286
        ).isActive = true
        return scroll
    }

    private func makeAppRow(_ app: AudioAppInfo) -> NSView {
        let row = NSView()

        let icon = app.icon.copy() as? NSImage ?? app.icon
        icon.size = NSSize(width: 30, height: 30)
        let iconView = NSImageView(image: icon)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        NSLayoutConstraint.activate([
            iconView.widthAnchor.constraint(equalToConstant: 30),
            iconView.heightAnchor.constraint(equalToConstant: 30)
        ])

        let title = makeLabel(
            app.name,
            font: .systemFont(ofSize: 13, weight: .medium))
        title.lineBreakMode = .byTruncatingTail
        title.maximumNumberOfLines = 1

        let identifier = app.persistenceIdentifier
        let mappedUID = routeManager.selectedDeviceUID(for: identifier)
        let outputName = mappedUID.flatMap { uid in
            routeManager.outputDevices.first(where: { $0.uid == uid })?.name
        } ?? "System Default"
        let routeError = routeManager.routeErrors[identifier]
        let subtitle = makeLabel(
            routeError ?? outputName,
            font: .systemFont(ofSize: 10),
            color: routeError == nil ? .secondaryLabelColor : .systemRed)
        subtitle.lineBreakMode = .byTruncatingTail

        let labels = NSStackView(views: [title, subtitle])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 1
        labels.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)

        let output = OutputPickerButton()
        output.appIdentifier = identifier
        output.deviceUID = mappedUID
        output.title = ""
        output.image = symbol(
            routeManager.outputIconName(for: mappedUID),
            description: "Choose output device")
        output.imagePosition = .imageOnly
        output.isBordered = false
        output.target = self
        output.action = #selector(showOutputPicker(_:))
        output.contentTintColor = mappedUID == nil
            ? .secondaryLabelColor
            : .controlAccentColor
        output.wantsLayer = true
        output.layer?.cornerRadius = 7
        output.layer?.backgroundColor = mappedUID == nil
            ? NSColor.quaternaryLabelColor
                .withAlphaComponent(0.09).cgColor
            : NSColor.controlAccentColor
                .withAlphaComponent(0.15).cgColor
        output.toolTip = "Output: \(outputName)"
        output.setAccessibilityLabel("Output device for \(app.name)")
        output.setAccessibilityValue(outputName)
        NSLayoutConstraint.activate([
            output.widthAnchor.constraint(equalToConstant: 34),
            output.heightAnchor.constraint(equalToConstant: 30)
        ])
        appOutputButtons.append(output)

        let stack = NSStackView(
            views: [iconView, labels, makeFlexibleSpacer(), output])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 4),
            stack.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -4),
            stack.topAnchor.constraint(equalTo: row.topAnchor, constant: 5),
            stack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -5),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 54)
        ])
        return row
    }

    private func makeEmptyAppsView() -> NSView {
        let icon = NSImageView(
            image: symbol("waveform.slash", description: "No audio applications"))
        icon.contentTintColor = .tertiaryLabelColor
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 24)
        ])

        let title = makeLabel(
            "No applications currently playing audio",
            font: .systemFont(ofSize: 12, weight: .medium),
            color: .secondaryLabelColor)
        let detail = makeLabel(
            "Start playback and the app will appear here.",
            font: .systemFont(ofSize: 10),
            color: .tertiaryLabelColor)
        let labels = NSStackView(views: [title, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2

        let stack = NSStackView(
            views: [icon, labels, makeFlexibleSpacer()])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 6, bottom: 14, right: 6)
        return stack
    }

    private var virtualMicStatus: String {
        if !virtualMic.isEnabled {
            return "Virtual mic is off"
        }
        switch virtualMic.state {
        case .running:
            return "Mono mic active · 48 kHz"
        case .starting:
            return "Starting virtual mic…"
        case .stopped:
            return "Virtual mic stopped"
        case let .failed(message):
            return "Virtual mic error · \(message)"
        }
    }

    private var virtualMicStatusColor: NSColor {
        if !virtualMic.isEnabled {
            return .tertiaryLabelColor
        }
        switch virtualMic.state {
        case .running:
            return .systemGreen
        case .starting:
            return .systemOrange
        case .stopped, .failed:
            return .systemRed
        }
    }

    private var microphoneDetail: String {
        if !virtualMic.isEnabled {
            return "Choose a source now; it will be used when the virtual mic is enabled."
        }
        guard
            let uid = virtualMic.selectedInputUID,
            let input = CoreAudioService.inputDevices().first(
                where: { $0.uid == uid })
        else {
            return "MonoRoute Mic · one channel · 48 kHz"
        }
        let pair = input.inputChannels == 1
            ? "channel 1"
            : "channels \(input.preferredInputChannels.left)/" +
                "\(input.preferredInputChannels.right)"
        return "\(pair) → mono · MonoRoute Mic · 48 kHz"
    }

    @objc private func toggleVirtualMic(_ sender: NSSwitch) {
        virtualMic.setEnabled(sender.state == .on)
        rebuild()
    }

    @objc private func selectInput(_ sender: InputDeviceButton) {
        virtualMic.selectInput(uid: sender.deviceUID)
        rebuild()
    }

    @objc private func showOutputPicker(_ sender: OutputPickerButton) {
        if let current = outputPickerPopover, current.isShown {
            let shouldToggleClosed =
                outputPickerAppIdentifier == sender.appIdentifier
            closeOutputPicker(keepingParentOpen: true)
            if shouldToggleClosed {
                return
            }
        }

        let appIdentifier = sender.appIdentifier
        let picker = OutputDevicePickerController(
            devices: routeManager.outputDevices,
            selectedDeviceUID: routeManager.selectedDeviceUID(
                for: appIdentifier),
            iconNameForDevice: { [weak self] device in
                self?.routeManager.outputIconName(for: device) ??
                    OutputDeviceIconCatalog.automaticSymbolName(
                        for: device.name)
            },
            customIconNameForDevice: { [weak self] deviceUID in
                self?.routeManager.customOutputIconName(for: deviceUID)
            },
            onIconSelection: { [weak self] deviceUID, symbolName in
                guard let self else { return }
                self.routeManager.setOutputIconName(
                    symbolName, for: deviceUID)
                self.updateAppOutputIcons(for: deviceUID)
            },
            onSelection: { [weak self] deviceUID in
                guard let self else { return }
                self.routeManager.setRoute(
                    appIdentifier: appIdentifier,
                    deviceUID: deviceUID)
                self.closeOutputPicker(keepingParentOpen: true)
                self.rebuild()
            })

        let popover = NSPopover()
        popover.behavior = .semitransient
        popover.animates = true
        popover.contentViewController = picker
        popover.delegate = self
        _ = picker.view
        let pickerSize = picker.preferredContentSize
        picker.view.setFrameSize(pickerSize)
        popover.contentSize = pickerSize
        outputPickerPopover = popover
        outputPickerAppIdentifier = appIdentifier
        popover.show(
            relativeTo: sender.bounds,
            of: sender,
            preferredEdge: .maxX)
        popover.contentViewController?.view.window?.makeKey()
        startExternalClickMonitor()
    }

    private func updateAppOutputIcons(for deviceUID: String) {
        let iconName = routeManager.outputIconName(for: deviceUID)
        for button in appOutputButtons where button.deviceUID == deviceUID {
            button.image = symbol(
                iconName,
                description: "Choose output device")
        }
    }

    private func closeOutputPicker(keepingParentOpen: Bool) {
        guard let picker = outputPickerPopover else { return }
        stopExternalClickMonitor()
        if keepingParentOpen {
            pickerClosuresKeepingParentOpen.insert(ObjectIdentifier(picker))
        }
        picker.performClose(nil)
        if picker === outputPickerPopover {
            outputPickerPopover = nil
            outputPickerAppIdentifier = nil
        }
    }

    private func startExternalClickMonitor() {
        stopExternalClickMonitor()
        externalClickMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in
            DispatchQueue.main.async {
                guard
                    let self,
                    self.outputPickerPopover?.isShown == true
                else {
                    return
                }
                self.closeOutputPicker(keepingParentOpen: false)
            }
        }
    }

    private func stopExternalClickMonitor() {
        guard let externalClickMonitor else { return }
        NSEvent.removeMonitor(externalClickMonitor)
        self.externalClickMonitor = nil
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closedPopover = notification.object as? NSPopover else {
            return
        }
        let keepsParentOpen = pickerClosuresKeepingParentOpen.remove(
            ObjectIdentifier(closedPopover)) != nil
        if closedPopover === outputPickerPopover {
            stopExternalClickMonitor()
            outputPickerPopover = nil
            outputPickerAppIdentifier = nil
        }
        if !keepsParentOpen {
            onDismissPopover?()
        }
    }

    @objc private func toggleLoginItem(_ sender: NSMenuItem) {
        loginItem.setEnabled(!loginItem.isEnabled)
        if loginItem.requiresApproval {
            loginItem.openSystemSettings()
        }
        sender.state = loginItem.isEnabled ? .on : .off
        rebuild()
    }

    @objc private func showSettings(_ sender: NSButton) {
        let menu = NSMenu()
        let login = NSMenuItem(
            title: "Launch at Login",
            action: #selector(toggleLoginItem(_:)),
            keyEquivalent: "")
        login.target = self
        login.state = loginItem.isEnabled ? .on : .off
        menu.addItem(login)

        if loginItem.statusMessage != nil || loginItem.requiresApproval {
            let loginSettings = NSMenuItem(
                title: "Open Login Item Settings…",
                action: #selector(openLoginSettings),
                keyEquivalent: "")
            loginSettings.target = self
            menu.addItem(loginSettings)
        }

        menu.addItem(.separator())
        let install = NSMenuItem(
            title: "Install or Repair Virtual Mic…",
            action: #selector(installDriver),
            keyEquivalent: "")
        install.target = self
        menu.addItem(install)

        let log = NSMenuItem(
            title: "Open Log",
            action: #selector(openLog),
            keyEquivalent: "")
        log.target = self
        menu.addItem(log)

        menu.addItem(.separator())
        let quit = NSMenuItem(
            title: "Quit MonoRoute",
            action: #selector(quit),
            keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        menu.popUp(
            positioning: nil,
            at: NSPoint(x: sender.bounds.maxX, y: sender.bounds.minY),
            in: sender)
    }

    @objc private func installDriver() {
        onInstallDriver?()
    }

    @objc private func openLog() {
        onOpenLog?()
    }

    @objc private func openLoginSettings() {
        loginItem.openSystemSettings()
    }

    @objc private func quit() {
        onQuit?()
    }

    private func addFullWidth(_ view: NSView) {
        contentStack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: contentStack.widthAnchor).isActive = true
    }

    private func makeLabel(
        _ text: String,
        font: NSFont,
        color: NSColor = .labelColor
    ) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.font = font
        label.textColor = color
        label.isSelectable = false
        return label
    }

    private func sectionLabel(_ text: String) -> NSTextField {
        let label = makeLabel(
            text,
            font: .systemFont(ofSize: 11, weight: .semibold),
            color: .secondaryLabelColor)
        label.setContentHuggingPriority(.required, for: .horizontal)
        return label
    }

    private func makeFlexibleSpacer() -> NSView {
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        spacer.setContentCompressionResistancePriority(
            .defaultLow, for: .horizontal)
        return spacer
    }

    private func symbol(_ name: String, description: String) -> NSImage {
        NSImage(
            systemSymbolName: name,
            accessibilityDescription: description) ?? NSImage()
    }
}
