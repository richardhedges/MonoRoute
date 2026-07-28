import Foundation

@main
enum OutputDeviceIconCatalogTests {
    static func main() {
        let cases: [(String, String)] = [
            ("Chat (GoXLRMini)", "headphones"),
            ("Chat Mic (GoXLRMini)", "slider.horizontal.3"),
            ("Game (GoXLRMini)", "gamecontroller.fill"),
            ("Music (GoXLRMini)", "music.note"),
            ("GoXLRMini", "slider.horizontal.3"),
            ("Wave Link Voice Chat", "headphones"),
            ("Wave Link Game", "gamecontroller.fill"),
            ("Wave Link Music", "music.note"),
            ("Wave Link Browser", "globe"),
            ("SteelSeries Sonar - Chat", "headphones"),
            ("SteelSeries Sonar - Gaming", "gamecontroller.fill"),
            ("SteelSeries Sonar - Media", "music.note.list"),
            ("SteelSeries Sonar - Aux", "slider.horizontal.3"),
            ("Chat A (RØDECaster)", "headphones"),
            ("Game (RODECaster)", "gamecontroller.fill"),
            ("Music (RODECaster)", "music.note"),
            ("System (RODECaster)", "speaker.wave.2.fill"),
            ("BEACN Chat", "headphones"),
            ("BEACN Game", "gamecontroller.fill"),
            ("BEACN Music", "music.note"),
            ("BEACN Browser", "globe"),
            ("WH-1000XM4", "headphones"),
            ("Studio Display", "display"),
            ("Generic Game Interface", "speaker.wave.2.fill")
        ]

        var failures: [String] = []
        for (deviceName, expected) in cases {
            let actual = OutputDeviceIconCatalog
                .automaticSymbolName(for: deviceName)
            if actual != expected {
                failures.append(
                    "\(deviceName): expected \(expected), got \(actual)")
            }
        }

        if failures.isEmpty {
            print("Output device icon inference passed.")
        } else {
            for failure in failures {
                FileHandle.standardError.write(
                    Data("\(failure)\n".utf8))
            }
            exit(1)
        }
    }
}
