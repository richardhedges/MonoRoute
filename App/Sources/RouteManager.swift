import Foundation

@MainActor
final class RouteManager {
    private(set) var activeApps: [AudioAppInfo] = []
    private(set) var outputDevices: [AudioDeviceInfo] = []
    private(set) var routeErrors: [String: String] = [:]
    var onChanged: (() -> Void)?

    private let defaults = UserDefaults.standard
    private let mappingsKey = "applicationOutputMappings"
    private var routes: [String: ProcessRoute] = [:]
    private var mappings: [String: String]

    init() {
        mappings = defaults.dictionary(
            forKey: mappingsKey) as? [String: String] ?? [:]
    }

    func selectedDeviceUID(for appIdentifier: String) -> String? {
        mappings[appIdentifier]
    }

    func setRoute(appIdentifier: String, deviceUID: String?) {
        if let deviceUID {
            mappings[appIdentifier] = deviceUID
        } else {
            mappings.removeValue(forKey: appIdentifier)
        }
        defaults.set(mappings, forKey: mappingsKey)
        refresh()
    }

    func refresh() {
        let newApps = AudioProcessMonitor.activeOutputApps()
        let newOutputs = CoreAudioService.outputDevices()
        let appsByIdentifier = Dictionary(
            newApps.map { ($0.persistenceIdentifier, $0) },
            uniquingKeysWith: { _, latest in latest })
        let outputsByUID = Dictionary(
            newOutputs.map { ($0.uid, $0) },
            uniquingKeysWith: { _, latest in latest })

        var obsoleteRouteIDs: [String] = []
        for (identifier, route) in routes {
            guard
                let app = appsByIdentifier[identifier],
                let mappedUID = mappings[identifier],
                outputsByUID[mappedUID] != nil,
                route.targetDeviceUID == mappedUID,
                route.processObjectIDs == app.processObjectIDs
            else {
                route.stop()
                obsoleteRouteIDs.append(identifier)
                continue
            }
        }
        for identifier in obsoleteRouteIDs {
            routes.removeValue(forKey: identifier)
        }

        for app in newApps {
            let identifier = app.persistenceIdentifier
            guard routes[identifier] == nil,
                  let mappedUID = mappings[identifier],
                  let target = outputsByUID[mappedUID]
            else {
                continue
            }

            let route = ProcessRoute(app: app, targetDevice: target)
            do {
                try route.start()
                routes[identifier] = route
                routeErrors.removeValue(forKey: identifier)
            } catch {
                route.stop()
                routeErrors[identifier] = error.localizedDescription
            }
        }

        for identifier in routeErrors.keys
        where mappings[identifier] == nil || appsByIdentifier[identifier] == nil {
            routeErrors.removeValue(forKey: identifier)
        }

        let changed = activeApps != newApps || outputDevices != newOutputs
        activeApps = newApps
        outputDevices = newOutputs
        if changed {
            onChanged?()
        }
    }

    func stopAll() {
        for route in routes.values {
            route.stop()
        }
        routes.removeAll()
    }
}
