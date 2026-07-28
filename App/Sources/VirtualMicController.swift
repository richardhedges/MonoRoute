import Foundation

@MainActor
final class VirtualMicController {
    enum State: Equatable {
        case stopped
        case starting
        case running
        case failed(String)

        var label: String {
            switch self {
            case .stopped: return "Stopped"
            case .starting: return "Starting…"
            case .running: return "Running"
            case let .failed(message): return "Error: \(message)"
            }
        }
    }

    private(set) var state: State = .stopped
    private(set) var selectedInputUID: String?
    private(set) var isEnabled: Bool
    var onStateChanged: (() -> Void)?

    private var process: Process?
    private let defaults = UserDefaults.standard
    private let inputDefaultsKey = "virtualMicInputUID"
    private let enabledDefaultsKey = "virtualMicEnabled"

    init() {
        selectedInputUID = defaults.string(forKey: inputDefaultsKey)
        if defaults.object(forKey: enabledDefaultsKey) == nil {
            isEnabled = true
        } else {
            isEnabled = defaults.bool(forKey: enabledDefaultsKey)
        }
    }

    func startIfEnabled() {
        if isEnabled {
            start()
        } else {
            state = .stopped
            onStateChanged?()
        }
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        defaults.set(enabled, forKey: enabledDefaultsKey)
        if enabled {
            start()
        } else {
            stop()
        }
    }

    func start() {
        let inputs = CoreAudioService.inputDevices()
        guard !inputs.isEmpty else {
            state = .failed("No input devices available")
            onStateChanged?()
            return
        }

        if selectedInputUID == nil ||
            !inputs.contains(where: { $0.uid == selectedInputUID }) {
            let defaultID = CoreAudioService.defaultInputDeviceID()
            selectedInputUID =
                inputs.first(where: { $0.id == defaultID })?.uid ??
                inputs.first?.uid
        }
        guard let selectedInputUID else {
            state = .failed("No input selected")
            onStateChanged?()
            return
        }
        launchBridge(inputUID: selectedInputUID)
    }

    func selectInput(uid: String) {
        selectedInputUID = uid
        defaults.set(uid, forKey: inputDefaultsKey)
        if isEnabled {
            launchBridge(inputUID: uid)
        } else {
            onStateChanged?()
        }
    }

    func stop() {
        guard let process else {
            state = .stopped
            onStateChanged?()
            return
        }
        process.terminationHandler = nil
        if process.isRunning {
            process.terminate()
            let deadline = Date().addingTimeInterval(1)
            while process.isRunning && Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        self.process = nil
        state = .stopped
        onStateChanged?()
    }

    private func launchBridge(inputUID: String) {
        stop()
        guard let bridgeURL = Bundle.main.url(
            forResource: "MonoRouteBridge", withExtension: nil)
        else {
            state = .failed("Bridge executable missing")
            onStateChanged?()
            return
        }

        let task = Process()
        task.executableURL = bridgeURL
        task.arguments = [
            "--source-uid", inputUID,
            "--parent-pid", String(ProcessInfo.processInfo.processIdentifier)
        ]

        let logURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/MonoRoute.log")
        FileManager.default.createFile(
            atPath: logURL.path, contents: nil)
        if let handle = try? FileHandle(forWritingTo: logURL) {
            _ = try? handle.seekToEnd()
            task.standardOutput = handle
            task.standardError = handle
        }

        task.terminationHandler = { [weak self, weak task] process in
            Task { @MainActor in
                guard let self, self.process === task else { return }
                self.process = nil
                if process.terminationStatus == 0 {
                    self.state = .stopped
                } else {
                    self.state = .failed(
                        "bridge exited with status \(process.terminationStatus)")
                }
                self.onStateChanged?()
            }
        }

        do {
            state = .starting
            onStateChanged?()
            try task.run()
            process = task
            state = .running
            onStateChanged?()
        } catch {
            state = .failed(error.localizedDescription)
            onStateChanged?()
        }
    }
}
