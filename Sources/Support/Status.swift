import AppKit
import IOKit.ps
import Observation

/// The small things worth checking on a lock screen. Reads only while they are visible.
@MainActor @Observable
final class Status {
    struct Battery: Equatable {
        var level: Int
        var isCharging: Bool
        var symbol: String {
            switch level { case 88...: "battery.100percent"; case 63...: "battery.75percent"; case 38...: "battery.50percent"; case 13...: "battery.25percent"; default: "battery.0percent" }
        }
    }

    struct Accessory: Equatable, Identifiable {
        var id: String { name }
        var name: String
        var level: Int
        var kind: String

        var symbol: String {
            let text = (name + " " + kind).lowercased()
            if text.contains("airpods max") { return "airpods.max" }
            if text.contains("airpods pro") { return "airpods.pro" }
            if text.contains("airpods") { return "airpods" }
            if text.contains("mouse") { return "magicmouse" }
            if text.contains("trackpad") { return "rectangle.and.hand.point.up.left" }
            if text.contains("keyboard") { return "keyboard" }
            if text.contains("gamepad") || text.contains("controller") { return "gamecontroller" }
            return "headphones"
        }
    }

    struct Weather: Equatable {
        var celsius: Double
        var code: Int
        var isDay: Bool

        func temperature(fahrenheit: Bool) -> String { "\(Int((fahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded()))°" }

        /// WMO weather codes, as Open-Meteo reports them.
        var symbol: String {
            switch code {
            case 0, 1: isDay ? "sun.max.fill" : "moon.stars.fill"
            case 2: isDay ? "cloud.sun.fill" : "cloud.moon.fill"
            case 3: "cloud.fill"
            case 45, 48: "cloud.fog.fill"
            case 51...57: "cloud.drizzle.fill"
            case 61...67, 80...82: "cloud.rain.fill"
            case 71...77, 85, 86: "cloud.snow.fill"
            case 95...: "cloud.bolt.rain.fill"
            default: "cloud.fill"
            }
        }
    }

    private(set) var battery: Battery?
    private(set) var accessories: [Accessory] = []
    private(set) var weather: Weather?

    @ObservationIgnored private let preferences: Preferences
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var weatherAt = Date.distantPast
    @ObservationIgnored private var weatherPlace: Place?
    @ObservationIgnored private var accessoriesAt = Date.distantPast
    @ObservationIgnored var isWatched = false {
        didSet {
            timer?.invalidate()
            timer = nil
            guard isWatched else { return }
            refresh()
            timer = .scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
            timer?.tolerance = 10
        }
    }

    init(preferences: Preferences) { self.preferences = preferences }

    func refresh() {
        battery = Self.readBattery()
        if preferences.values.accessories, accessoriesAt.timeIntervalSinceNow < -240 {
            accessoriesAt = .now
            Task { accessories = await Self.readAccessories() }
        }
        guard preferences.values.weather, let place = preferences.values.place else { weather = nil; return }
        if place != weatherPlace || weatherAt.timeIntervalSinceNow < -1500 {
            weatherAt = .now
            weatherPlace = place
            Task { if let fresh = try? await Self.fetchWeather(place) { weather = fresh } else { weatherAt = .distantPast } }
        }
    }

    private static func readBattery() -> Battery? {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        let sources = IOPSCopyPowerSourcesList(info).takeRetainedValue() as [CFTypeRef]
        for source in sources {
            guard let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let level = d[kIOPSCurrentCapacityKey] as? Int, let full = d[kIOPSMaxCapacityKey] as? Int, full > 0 else { continue }
            return Battery(level: level * 100 / full, isCharging: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return nil
    }

    private nonisolated static func readAccessories() async -> [Accessory] {
        await Task.detached(priority: .utility) {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(filePath: "/usr/sbin/system_profiler")
            process.arguments = ["SPBluetoothDataType", "-json", "-timeout", "10"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return parseAccessories(data)
        }.value
    }

    nonisolated static func parseAccessories(_ data: Data) -> [Accessory] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sections = root["SPBluetoothDataType"] as? [[String: Any]] else { return [] }
        return sections.flatMap { $0["device_connected"] as? [[String: Any]] ?? [] }.flatMap { $0 }.compactMap { name, value in
            guard let info = value as? [String: Any] else { return nil }
            let levels = ["device_batteryLevelMain", "device_batteryLevelLeft", "device_batteryLevelRight"]
                .compactMap { (info[$0] as? String).flatMap { Int($0.filter(\.isNumber)) } }
            guard let level = levels.min() else { return nil }
            return Accessory(name: name, level: level, kind: info["device_minorType"] as? String ?? "")
        }.sorted { $0.name < $1.name }
    }

    // MARK: Weather, from Open-Meteo. No account, and only the chosen town is sent.

    private static func fetchWeather(_ place: Place) async throws -> Weather {
        struct Reply: Decodable { struct Now: Decodable { var temperature_2m: Double; var weather_code: Int; var is_day: Int }; var current: Now }
        let reply = try await Web.json(Reply.self, "https://api.open-meteo.com/v1/forecast", [
            "latitude": String(format: "%.2f", place.latitude), "longitude": String(format: "%.2f", place.longitude),
            "current": "temperature_2m,weather_code,is_day",
        ])
        return Weather(celsius: reply.current.temperature_2m, code: reply.current.weather_code, isDay: reply.current.is_day == 1)
    }

    static func places(named name: String) async throws -> [Place] {
        struct Reply: Decodable { struct Hit: Decodable { var name: String; var admin1: String?; var country: String?; var latitude: Double; var longitude: Double }; var results: [Hit]? }
        let reply = try await Web.json(Reply.self, "https://geocoding-api.open-meteo.com/v1/search", ["name": name, "count": "5"])
        return (reply.results ?? []).map {
            Place(name: [$0.name, $0.admin1, $0.country].compactMap(\.self).joined(separator: ", "), latitude: $0.latitude, longitude: $0.longitude)
        }
    }
}
