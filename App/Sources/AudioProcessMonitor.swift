import AppKit
import AudioToolbox
import Darwin
import Foundation

enum AudioProcessMonitor {
    // Process discovery and helper-to-parent grouping are adapted from FineTune's
    // GPL-3 AudioProcessMonitor:
    // https://github.com/ronitsingh10/FineTune
    static func activeOutputApps() -> [AudioAppInfo] {
        let processObjects = (try? CoreAudioService.processObjectIDs()) ?? []
        let runningApps = NSWorkspace.shared.runningApplications
        let appsByPID = Dictionary(
            runningApps.map { ($0.processIdentifier, $0) },
            uniquingKeysWith: { _, latest in latest })
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ownBundleID = Bundle.main.bundleIdentifier

        var grouped: [pid_t: AudioAppInfo] = [:]
        for objectID in processObjects {
            guard
                let pid = try? readPID(objectID),
                pid != ownPID,
                readRunningOutput(objectID)
            else {
                continue
            }

            let resolved = resolveApplication(
                pid: pid, appsByPID: appsByPID)
            let parentPID = resolved?.processIdentifier ?? pid
            let bundleID = resolved?.bundleIdentifier ??
                (try? CoreAudioService.readString(
                    object: objectID,
                    selector: kAudioProcessPropertyBundleID))
            let name = resolved?.localizedName ??
                bundleID?.components(separatedBy: ".").last ??
                "Process \(pid)"
            if bundleID == ownBundleID {
                continue
            }
            if isSystemAudioProcess(bundleID: bundleID, name: name) {
                continue
            }
            let icon = resolved?.icon ??
                NSImage(
                    systemSymbolName: "app.fill",
                    accessibilityDescription: name) ??
                NSImage()

            if let existing = grouped[parentPID] {
                let merged = Array(
                    Set(existing.processObjectIDs + [objectID])).sorted()
                grouped[parentPID] = AudioAppInfo(
                    pid: parentPID,
                    processObjectIDs: merged,
                    name: existing.name,
                    bundleID: existing.bundleID,
                    icon: existing.icon)
            } else {
                grouped[parentPID] = AudioAppInfo(
                    pid: parentPID,
                    processObjectIDs: [objectID],
                    name: name,
                    bundleID: bundleID,
                    icon: icon)
            }
        }
        return grouped.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private static func readPID(_ object: AudioObjectID) throws -> pid_t {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioProcessPropertyPID,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pid: pid_t = 0
        var size = UInt32(MemoryLayout<pid_t>.size)
        let status = AudioObjectGetPropertyData(
            object, &address, 0, nil, &size, &pid)
        guard status == noErr else {
            throw CoreAudioError.status(status, "Read process PID")
        }
        return pid
    }

    private static func readRunningOutput(_ object: AudioObjectID) -> Bool {
        (try? CoreAudioService.readUInt32(
            object: object,
            selector: kAudioProcessPropertyIsRunningOutput)) != 0
    }

    private static func resolveApplication(
        pid: pid_t,
        appsByPID: [pid_t: NSRunningApplication]
    ) -> NSRunningApplication? {
        var currentPID = pid
        var visited = Set<pid_t>()
        while currentPID > 1 && !visited.contains(currentPID) {
            visited.insert(currentPID)
            if let app = appsByPID[currentPID],
               app.bundleURL?.pathExtension == "app" {
                return app
            }
            var info = kinfo_proc()
            var size = MemoryLayout<kinfo_proc>.size
            var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, currentPID]
            guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else {
                break
            }
            let parent = info.kp_eproc.e_ppid
            guard parent != currentPID else { break }
            currentPID = parent
        }
        return nil
    }

    private static func isSystemAudioProcess(
        bundleID: String?,
        name: String
    ) -> Bool {
        let blockedPrefixes = [
            "com.apple.audio",
            "com.apple.coreaudio",
            "com.apple.systemsound",
            "com.apple.UserNotifications",
            "com.apple.notificationcenter",
            "com.apple.Siri",
            "com.apple.siri"
        ]
        if let bundleID,
           blockedPrefixes.contains(where: { bundleID.hasPrefix($0) }) {
            return true
        }
        let lowered = name.lowercased()
        return lowered.hasPrefix("coreaudiod") ||
            lowered.hasPrefix("audiomxd") ||
            lowered.hasPrefix("systemsoundserver")
    }
}
