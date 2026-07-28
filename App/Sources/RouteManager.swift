import Foundation

@MainActor
final class RouteManager {
    private(set) var activeApps: [AudioAppInfo] = []
    private(set) var outputDevices: [AudioDeviceInfo] = []
    private(set) var routeErrors: [String: String] = [:]
    var onChanged: (() -> Void)?

    private let defaults = UserDefaults.standard
    private let mappingsKey = "applicationOutputMappings"
    private let outputDeviceIconsKey = "outputDeviceIcons"
    private var routes: [String: ProcessRoute] = [:]
    private var startingRoutes: [String: ProcessRoute] = [:]
    private var mappings: [String: String]
    private var outputDeviceIcons: [String: String]

    init() {
        mappings = defaults.dictionary(
            forKey: mappingsKey) as? [String: String] ?? [:]
        outputDeviceIcons = defaults.dictionary(
            forKey: outputDeviceIconsKey) as? [String: String] ?? [:]
    }

    func selectedDeviceUID(for appIdentifier: String) -> String? {
        mappings[appIdentifier]
    }

    func outputIconName(for device: AudioDeviceInfo) -> String {
        outputDeviceIcons[device.uid] ??
            OutputDeviceIconCatalog.automaticSymbolName(for: device.name)
    }

    func outputIconName(for deviceUID: String?) -> String {
        guard let deviceUID else {
            return OutputDeviceIconCatalog.systemDefaultSymbolName
        }
        if let icon = outputDeviceIcons[deviceUID] {
            return icon
        }
        guard let device = outputDevices.first(
            where: { $0.uid == deviceUID })
        else {
            return "speaker.wave.2.fill"
        }
        return OutputDeviceIconCatalog.automaticSymbolName(for: device.name)
    }

    func customOutputIconName(for deviceUID: String) -> String? {
        outputDeviceIcons[deviceUID]
    }

    func setOutputIconName(_ symbolName: String?, for deviceUID: String) {
        if let symbolName,
           OutputDeviceIconCatalog.presetSymbolNames.contains(symbolName) {
            outputDeviceIcons[deviceUID] = symbolName
        } else {
            outputDeviceIcons.removeValue(forKey: deviceUID)
        }
        if outputDeviceIcons.isEmpty {
            defaults.removeObject(forKey: outputDeviceIconsKey)
        } else {
            defaults.set(outputDeviceIcons, forKey: outputDeviceIconsKey)
        }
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

        var obsoleteStartingRouteIDs: [String] = []
        for (identifier, route) in startingRoutes {
            guard
                let app = appsByIdentifier[identifier],
                let mappedUID = mappings[identifier],
                outputsByUID[mappedUID] != nil,
                route.targetDeviceUID == mappedUID,
                route.processObjectIDs == app.processObjectIDs
            else {
                obsoleteStartingRouteIDs.append(identifier)
                continue
            }
        }
        for identifier in obsoleteStartingRouteIDs {
            startingRoutes.removeValue(forKey: identifier)
        }

        for app in newApps {
            let identifier = app.persistenceIdentifier
            guard routes[identifier] == nil,
                  startingRoutes[identifier] == nil,
                  let mappedUID = mappings[identifier],
                  let target = outputsByUID[mappedUID]
            else {
                continue
            }

            let route = ProcessRoute(app: app, targetDevice: target)
            startingRoutes[identifier] = route
            routeErrors.removeValue(forKey: identifier)
            start(route, for: app)
            scheduleSlowStartNotice(
                appIdentifier: identifier,
                route: route)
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
        startingRoutes.removeAll()
        for route in routes.values {
            route.stop()
        }
        routes.removeAll()
    }

    private func start(_ route: ProcessRoute, for app: AudioAppInfo) {
        let identifier = app.persistenceIdentifier
        Task.detached(priority: .userInitiated) { [weak self] in
            let errorMessage: String?
            do {
                try route.start()
                errorMessage = nil
            } catch {
                route.stop()
                errorMessage = error.localizedDescription
            }
            await self?.finishStart(
                route,
                appIdentifier: identifier,
                errorMessage: errorMessage)
        }
    }

    private func scheduleSlowStartNotice(
        appIdentifier: String,
        route: ProcessRoute
    ) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard let self,
                  self.startingRoutes[appIdentifier] === route
            else {
                return
            }
            self.routeErrors[appIdentifier] =
                "Waiting for Core Audio to start this route…"
            self.onChanged?()
        }
    }

    private func finishStart(
        _ route: ProcessRoute,
        appIdentifier: String,
        errorMessage: String?
    ) {
        guard startingRoutes[appIdentifier] === route else {
            Task.detached(priority: .utility) {
                route.stop()
            }
            return
        }
        startingRoutes.removeValue(forKey: appIdentifier)

        if let errorMessage {
            routeErrors[appIdentifier] = errorMessage
            onChanged?()
            return
        }

        guard
            mappings[appIdentifier] == route.targetDeviceUID,
            let app = activeApps.first(where: {
                $0.persistenceIdentifier == appIdentifier
            }),
            app.processObjectIDs == route.processObjectIDs
        else {
            Task.detached(priority: .utility) {
                route.stop()
            }
            return
        }

        routes[appIdentifier] = route
        routeErrors.removeValue(forKey: appIdentifier)
        onChanged?()
    }
}
