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
        let name = deviceName
            .folding(options: [.caseInsensitive, .diacriticInsensitive],
                     locale: .current)
            .lowercased()
        let words = Set(name.split {
            !$0.isLetter && !$0.isNumber
        }.map(String.init))

        if let channelSymbol = channelSymbolName(
            for: name,
            words: words
        ) {
            return channelSymbol
        }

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

    private static func channelSymbolName(
        for name: String,
        words: Set<String>
    ) -> String? {
        let isGoXLR = name.contains("goxlr") ||
            name.contains("go xlr")
        let isWaveLink = name.contains("wave link")
        let isSonar = name.contains("steelseries sonar") ||
            (name.contains("sonar") &&
                !name.contains("sonarworks"))
        let isRODECaster = name.contains("rodecaster") ||
            name.contains("rødecaster")
        let isBEACN = name.contains("beacn")

        guard isGoXLR || isWaveLink || isSonar ||
            isRODECaster || isBEACN
        else {
            return nil
        }

        // GoXLR's Chat Mic is a recording path, not its Chat playback
        // channel. Keep any bidirectional aggregate exposing it mixer-like.
        if isGoXLR && words.contains("chat") &&
            words.contains("mic") {
            return "slider.horizontal.3"
        }
        if words.contains("game") || words.contains("gaming") {
            return "gamecontroller.fill"
        }
        if words.contains("music") {
            return "music.note"
        }
        if isSonar && words.contains("media") {
            return "music.note.list"
        }
        if words.contains("chat") {
            return "headphones"
        }
        if words.contains("browser") {
            return "globe"
        }
        if words.contains("sfx") || words.contains("sample") ||
            words.contains("sampler") {
            return "waveform"
        }
        if words.contains("system") || words.contains("main") {
            return "speaker.wave.2.fill"
        }
        if words.contains("aux") {
            return "slider.horizontal.3"
        }
        return nil
    }
}
