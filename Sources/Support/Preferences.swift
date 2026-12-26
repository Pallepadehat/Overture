import Foundation
import Observation

enum MotionPolicy: String, Codable, CaseIterable, Identifiable {
    case always, onPower, never
    var id: Self { self }
    var title: String {
        switch self {
        case .always: "Always"
        case .onPower: "On power"
        case .never: "Never"
        }
    }
}

enum ShuffleInterval: Int, Codable, CaseIterable, Identifiable {
    case off = 0, quarterHour = 900, hour = 3600, day = 86400
    var id: Self { self }
    var title: String {
        switch self {
        case .off: "Off"
        case .quarterHour: "15 min"
        case .hour: "Hourly"
        case .day: "Daily"
        }
    }
}

enum ClockFace: String, Codable, CaseIterable, Identifiable {
    case serif, rounded, grotesk, tall
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum FloatingStyle: String, Codable, CaseIterable, Identifiable {
    case art, compact
    var id: Self { self }
    var title: String { self == .art ? "Large art" : "Compact" }
}

enum FloatingPage: String, Codable { case art, lyrics, queue }

enum GlassLook: String, Codable, CaseIterable, Identifiable {
    case clear, tinted, dark
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

enum HotKeyChoice: String, Codable, CaseIterable, Identifiable {
    case off, controlOptionM, controlOptionSpace, optionCommandM
    var id: Self { self }
    var title: String {
        switch self { case .off: "Off"; case .controlOptionM: "⌃⌥M"; case .controlOptionSpace: "⌃⌥Space"; case .optionCommandM: "⌥⌘M" }
    }
}

struct Place: Codable, Equatable, Hashable {
    var name: String
    var latitude: Double
    var longitude: Double
}

struct SettingsValues: Codable, Equatable {
    // Wallpaper
    var desktopEnabled = true
    var sameOnAllDisplays = true
    var wallpaper = "fins.steel"
    var wallpaperByDisplay: [String: String] = [:]
    var motion = MotionPolicy.onPower
    var smoothMotion = false
    var spatial = true
    var spatialStrength = 0.6
    var shuffle = ShuffleInterval.off
    /// Shuffles among the favorites, once there are at least two.
    var shuffleFavorites = false
    /// Newest first.
    var favorites: [String] = []
    /// Off by default: macOS cannot hand back an Aerial once it has been replaced.
    var matchSystemWallpaper = false

    // Media
    var mediaEnabled = true
    var onlineArtwork = true
    var musicVideos = true
    var artOnDesktop = false
    var otherApps = true
    /// Listens to the player's output to drive the glow and waveform.
    var reactive = true
    var glow = true
    var glowStrength = 0.8
    var equalizer = false
    var equalizerGains: [Double] = [0, 0, 0, 0, 0]

    // Players
    var island = true
    var islandOnAllDisplays = true
    var islandPeek = true
    var menuBarPlayer = true
    var dockPlayer = true
    var floatingPlayer = false
    var floatingStyle = FloatingStyle.art
    var floatingArtWidth = 286.0
    var floatingCompactWidth = 340.0
    /// Stays where it is, whatever is dragged.
    var floatingLocked = false
    var floatingOnTop = true
    var floatingPage = FloatingPage.art
    /// Whether the lists of what plays next were left open.
    var floatingQueue = false
    var dockQueue = true
    var glass = GlassLook.clear
    var hotKey = HotKeyChoice.controlOptionM
    var searchAppleMusic = true

    // Lock Screen
    var lockEnabled = true
    var lockPlayer = true
    var lockExpanded = false
    var lyrics = true
    var clock = true
    var clockFace = ClockFace.serif
    var clockSize = 1.0
    var clockStretch = 1.0
    var subjectInFront = true

    // Overlays
    var battery = true
    var accessories = true
    var weather = false
    var place: Place?
    var fahrenheit = Locale.current.measurementSystem == .us
}

@MainActor @Observable
final class Preferences {
    private static let key = "settings"
    private let store: UserDefaults
    /// Launches with test arguments leave the saved settings alone.
    @ObservationIgnored let isTemporary: Bool

    var values: SettingsValues {
        didSet {
            guard values != oldValue else { return }
            onChange?(oldValue, values)
            guard !isTemporary, saving == nil else { return }
            // Dragging a slider changes this many times a second.
            saving = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                self?.save()
            }
        }
    }
    @ObservationIgnored private var saving: Task<Void, Never>?

    func save() {
        guard !isTemporary, saving != nil else { return }
        saving?.cancel()
        saving = nil
        if let data = try? JSONEncoder().encode(values) { store.set(data, forKey: Self.key) }
    }

    @ObservationIgnored var onChange: ((SettingsValues, SettingsValues) -> Void)?

    init(store: UserDefaults = .standard) {
        self.store = store
        isTemporary = store === UserDefaults.standard && CommandLine.arguments.contains { $0.hasPrefix("--") }
        values = store.data(forKey: Self.key).flatMap(Self.decode) ?? SettingsValues()
    }

    var hasSaved: Bool { store.data(forKey: Self.key) != nil }
    /// Before setup, everything is off.
    func startOver() { values = .beforeSetup }

    /// Overlays stored values on the defaults, so adding a setting never resets the others.
    nonisolated static func decode(_ data: Data) -> SettingsValues? {
        guard var stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let base = try? JSONEncoder().encode(SettingsValues()),
              let defaults = try? JSONSerialization.jsonObject(with: base) as? [String: Any]
        else { return nil }
        // 0.1 had a choice of source. "Only Music" is now simply not following other apps.
        if let source = stored.removeValue(forKey: "source") as? String { stored["otherApps"] = source == "music" ? false : source == "spotify" ? true : stored["otherApps"] }
        func values(_ changes: [String: Any]) -> SettingsValues? {
            (try? JSONSerialization.data(withJSONObject: defaults.merging(changes) { $1 })).flatMap { try? JSONDecoder().decode(SettingsValues.self, from: $0) }
        }
        // A value from another version, such as a choice that no longer exists, only loses itself.
        return values(stored) ?? values(stored.filter { values([$0.key: $0.value]) != nil })
    }
}
