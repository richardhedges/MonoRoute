import AppKit
import AudioToolbox

struct AudioDeviceInfo: Hashable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let inputChannels: Int
    let outputChannels: Int
    let sampleRate: Double
    let preferredInputChannels: (left: Int, right: Int)
    let preferredOutputChannels: (left: Int, right: Int)

    static func == (lhs: AudioDeviceInfo, rhs: AudioDeviceInfo) -> Bool {
        lhs.uid == rhs.uid
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(uid)
    }
}

struct AudioAppInfo: Hashable {
    let pid: pid_t
    let processObjectIDs: [AudioObjectID]
    let name: String
    let bundleID: String?
    let icon: NSImage

    var persistenceIdentifier: String {
        bundleID ?? "pid:\(pid)"
    }

    static func == (lhs: AudioAppInfo, rhs: AudioAppInfo) -> Bool {
        lhs.persistenceIdentifier == rhs.persistenceIdentifier &&
            lhs.processObjectIDs == rhs.processObjectIDs
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(persistenceIdentifier)
    }
}

final class RouteSelection: NSObject {
    let appIdentifier: String
    let deviceUID: String?

    init(appIdentifier: String, deviceUID: String?) {
        self.appIdentifier = appIdentifier
        self.deviceUID = deviceUID
    }
}
