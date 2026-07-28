import AppKit
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let virtualMic = VirtualMicController()
    private let routeManager = RouteManager()
    private let loginItem = LoginItemController()

    private var statusItem: NSStatusItem!
    private let popover = NSPopover()
    private var popoverController: MonoRoutePopoverController!
    private var refreshTimer: Timer?
    private var installError: String?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.squareLength)
        configureStatusButton()

        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        popoverController = MonoRoutePopoverController(
            virtualMic: virtualMic,
            routeManager: routeManager,
            loginItem: loginItem,
            installErrorProvider: { [weak self] in self?.installError })
        popoverController.onInstallDriver = { [weak self] in
            self?.installVirtualMic()
        }
        popoverController.onOpenLog = { [weak self] in
            self?.openLog()
        }
        popoverController.onDismissPopover = { [weak self] in
            self?.popover.performClose(nil)
        }
        popoverController.onQuit = {
            NSApp.terminate(nil)
        }
        popover.contentViewController = popoverController
        _ = popoverController.view

        virtualMic.onStateChanged = { [weak self] in
            self?.updateStatusIcon()
            self?.popoverController?.refresh()
            self?.syncPopoverSize()
        }
        routeManager.onChanged = { [weak self] in
            self?.popoverController?.refresh()
            self?.syncPopoverSize()
        }

        virtualMic.startIfEnabled()
        routeManager.refresh()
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

    private func configureStatusButton() {
        guard let button = statusItem.button else { return }
        let image = NSImage(
            systemSymbolName: "waveform",
            accessibilityDescription: "MonoRoute")
        image?.isTemplate = true
        button.image = image
        button.imagePosition = .imageOnly
        button.toolTip = "MonoRoute"
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.sendAction(on: [.leftMouseUp])
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
            return
        }
        routeManager.refresh()
        popoverController.refresh()
        syncPopoverSize()
        popover.show(
            relativeTo: sender.bounds,
            of: sender,
            preferredEdge: .minY)
        syncPopoverSize()
        popover.contentViewController?.view.window?.makeKey()
    }

    private func syncPopoverSize() {
        guard popoverController != nil else { return }
        var size = popoverController.preferredContentSize
        size.width = 470
        popoverController.view.setFrameSize(size)
        popover.contentSize = size
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        if !virtualMic.isEnabled {
            button.contentTintColor = .secondaryLabelColor
            return
        }
        switch virtualMic.state {
        case .running:
            button.contentTintColor = nil
        case .starting:
            button.contentTintColor = .systemOrange
        case .stopped, .failed:
            button.contentTintColor = .systemRed
        }
    }

    private func installVirtualMic() {
        guard
            let scriptURL = Bundle.main.url(
                forResource: "install-driver", withExtension: "sh"),
            let driverURL = Bundle.main.url(
                forResource: "MonoRouteMic", withExtension: "driver")
        else {
            installError = "Installer resources are missing"
            popoverController.refresh()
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
                self.virtualMic.startIfEnabled()
                self.popoverController.refresh()
            }
        }
        popoverController.refresh()
    }

    private func openLog() {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MonoRoute.log")
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
        NSWorkspace.shared.open(url)
    }

    private func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
