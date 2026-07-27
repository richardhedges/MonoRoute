import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let virtualMic = VirtualMicController()
    private let routeManager = RouteManager()
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var refreshTimer: Timer?
    private var installError: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.squareLength)
        let image = NSImage(
            systemSymbolName: "point.3.connected.trianglepath.dotted",
            accessibilityDescription: "MonoRoute")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = "MonoRoute"

        menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        virtualMic.onStateChanged = { [weak self] in
            self?.updateStatusIcon()
        }
        routeManager.onChanged = { [weak self] in
            self?.updateStatusIcon()
        }

        routeManager.refresh()
        virtualMic.start()
        refreshTimer = Timer.scheduledTimer(
            withTimeInterval: 2.0, repeats: true
        ) { [weak self] _ in
            Task { @MainActor in
                self?.routeManager.refresh()
            }
        }
        updateStatusIcon()
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        routeManager.stopAll()
        virtualMic.stop()
    }

    func menuWillOpen(_ menu: NSMenu) {
        routeManager.refresh()
        rebuildMenu()
    }

    private func updateStatusIcon() {
        switch virtualMic.state {
        case .running:
            statusItem.button?.contentTintColor = nil
        case .starting:
            statusItem.button?.contentTintColor = .systemOrange
        case .stopped, .failed:
            statusItem.button?.contentTintColor = .systemRed
        }
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        let title = NSMenuItem(title: "MonoRoute", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())

        let status = NSMenuItem(
            title: "Virtual mic: \(virtualMic.state.label)",
            action: nil,
            keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)

        if let installError {
            let errorItem = NSMenuItem(
                title: "Install error: \(installError)",
                action: nil,
                keyEquivalent: "")
            errorItem.isEnabled = false
            menu.addItem(errorItem)
        }

        let sourceItem = NSMenuItem(
            title: "Microphone source",
            action: nil,
            keyEquivalent: "")
        let sourceMenu = NSMenu()
        let inputs = CoreAudioService.inputDevices()
        for input in inputs {
            let item = NSMenuItem(
                title: "\(input.name)  (\(input.inputChannels) ch)",
                action: #selector(selectInput(_:)),
                keyEquivalent: "")
            item.target = self
            item.representedObject = input.uid
            item.state =
                input.uid == virtualMic.selectedInputUID ? .on : .off
            item.toolTip =
                "Auto channels \(input.preferredInputChannels.left)/" +
                "\(input.preferredInputChannels.right), " +
                "\(Int(input.sampleRate)) Hz"
            sourceMenu.addItem(item)
        }
        if inputs.isEmpty {
            let none = NSMenuItem(
                title: "No input devices found",
                action: nil,
                keyEquivalent: "")
            none.isEnabled = false
            sourceMenu.addItem(none)
        }
        sourceItem.submenu = sourceMenu
        menu.addItem(sourceItem)

        let restart = NSMenuItem(
            title: "Restart virtual mic",
            action: #selector(restartVirtualMic),
            keyEquivalent: "")
        restart.target = self
        menu.addItem(restart)

        let install = NSMenuItem(
            title: "Install or repair virtual mic…",
            action: #selector(installVirtualMic),
            keyEquivalent: "")
        install.target = self
        menu.addItem(install)

        menu.addItem(.separator())

        let routingHeader = NSMenuItem(
            title: "Application outputs",
            action: nil,
            keyEquivalent: "")
        routingHeader.isEnabled = false
        menu.addItem(routingHeader)

        if routeManager.activeApps.isEmpty {
            let noApps = NSMenuItem(
                title: "No applications currently playing audio",
                action: nil,
                keyEquivalent: "")
            noApps.isEnabled = false
            menu.addItem(noApps)
        } else {
            for app in routeManager.activeApps {
                let appItem = NSMenuItem(
                    title: app.name,
                    action: nil,
                    keyEquivalent: "")
                let icon = app.icon.copy() as? NSImage
                icon?.size = NSSize(width: 16, height: 16)
                appItem.image = icon

                let appMenu = NSMenu()
                let current = routeManager.selectedDeviceUID(
                    for: app.persistenceIdentifier)

                let unmanaged = NSMenuItem(
                    title: "System Default (Unmanaged)",
                    action: #selector(selectApplicationRoute(_:)),
                    keyEquivalent: "")
                unmanaged.target = self
                unmanaged.representedObject = RouteSelection(
                    appIdentifier: app.persistenceIdentifier,
                    deviceUID: nil)
                unmanaged.state = current == nil ? .on : .off
                appMenu.addItem(unmanaged)
                appMenu.addItem(.separator())

                for output in routeManager.outputDevices {
                    let outputItem = NSMenuItem(
                        title: output.name,
                        action: #selector(selectApplicationRoute(_:)),
                        keyEquivalent: "")
                    outputItem.target = self
                    outputItem.representedObject = RouteSelection(
                        appIdentifier: app.persistenceIdentifier,
                        deviceUID: output.uid)
                    outputItem.state =
                        current == output.uid ? .on : .off
                    appMenu.addItem(outputItem)
                }

                if let error = routeManager.routeErrors[
                    app.persistenceIdentifier] {
                    appMenu.addItem(.separator())
                    let errorItem = NSMenuItem(
                        title: "Route error: \(error)",
                        action: nil,
                        keyEquivalent: "")
                    errorItem.isEnabled = false
                    appMenu.addItem(errorItem)
                }
                appItem.submenu = appMenu
                menu.addItem(appItem)
            }
        }

        menu.addItem(.separator())
        let invariant = NSMenuItem(
            title: "System input/output defaults are never changed",
            action: nil,
            keyEquivalent: "")
        invariant.isEnabled = false
        menu.addItem(invariant)

        let logs = NSMenuItem(
            title: "Open Log",
            action: #selector(openLog),
            keyEquivalent: "")
        logs.target = self
        menu.addItem(logs)

        let quit = NSMenuItem(
            title: "Quit MonoRoute",
            action: #selector(quit),
            keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
    }

    @objc private func selectInput(_ sender: NSMenuItem) {
        guard let uid = sender.representedObject as? String else { return }
        virtualMic.selectInput(uid: uid)
        rebuildMenu()
    }

    @objc private func selectApplicationRoute(_ sender: NSMenuItem) {
        guard let selection = sender.representedObject as? RouteSelection else {
            return
        }
        routeManager.setRoute(
            appIdentifier: selection.appIdentifier,
            deviceUID: selection.deviceUID)
        rebuildMenu()
    }

    @objc private func restartVirtualMic() {
        virtualMic.start()
        rebuildMenu()
    }

    @objc private func installVirtualMic() {
        guard
            let scriptURL = Bundle.main.url(
                forResource: "install-driver", withExtension: "sh"),
            let driverURL = Bundle.main.url(
                forResource: "MonoRouteMic", withExtension: "driver")
        else {
            installError = "Installer resources are missing"
            rebuildMenu()
            return
        }

        let command =
            "/bin/zsh \(shellQuote(scriptURL.path)) " +
            "\(shellQuote(driverURL.path))"
        let escaped = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = NSAppleScript(
            source: "do shell script \"\(escaped)\" with administrator privileges")
        var errorInfo: NSDictionary?
        appleScript?.executeAndReturnError(&errorInfo)
        if let errorInfo {
            installError =
                errorInfo[NSAppleScript.errorMessage] as? String ??
                "Administrator installation failed"
        } else {
            installError = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                self.virtualMic.start()
                self.rebuildMenu()
            }
        }
    }

    @objc private func openLog() {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MonoRoute.log")
        NSWorkspace.shared.open(url)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
