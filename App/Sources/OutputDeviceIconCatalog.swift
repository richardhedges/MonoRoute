import Foundation

enum OutputDeviceIconCatalog {
    struct Preset {
        let symbolName: String
        let label: String
    }

    static let systemDefaultSymbolName = "macbook.and.iphone"

    static let presets: [Preset] = [
        Preset(symbolName: "headphones", label: "Headphones"),
        Preset(symbolName: "tv", label: "TV"),
        Preset(symbolName: "display", label: "Monitor"),
        Preset(symbolName: "speaker.wave.2.fill", label: "Speaker"),
        Preset(symbolName: "hifispeaker.fill", label: "Hi-Fi Speaker"),
        Preset(symbolName: "hifispeaker.2.fill", label: "Stereo Speakers"),
        Preset(symbolName: "gamecontroller.fill", label: "Game Controller"),
        Preset(symbolName: "music.note", label: "Music Note"),
        Preset(symbolName: "music.note.list", label: "Music List"),
        Preset(symbolName: "waveform", label: "Waveform"),
        Preset(symbolName: "radio.fill", label: "Radio"),
        Preset(symbolName: "laptopcomputer", label: "Laptop"),
        Preset(symbolName: "desktopcomputer", label: "Desktop"),
        Preset(symbolName: "homepodmini.fill", label: "Smart Speaker"),
        Preset(symbolName: "airplayaudio", label: "AirPlay Audio")
    ]

    static var presetSymbolNames: Set<String> {
        Set(presets.map(\.symbolName))
    }

    static func automaticSymbolName(for deviceName: String) -> String {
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
}
