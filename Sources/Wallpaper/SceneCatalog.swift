import Foundation

/// A wallpaper drawn by the GPU at whatever resolution the display has.
struct SceneSpec: Equatable, Hashable {
    enum Kind: Int32, CaseIterable {
        case fins, silk, dunes, fluted, aurora, peaks, tide, eclipse, orbit, nebula, marble, petals, mesh, bokeh, spheres, paper, mosaic

        var collection: SceneCollection {
            switch self {
            case .dunes, .aurora, .peaks, .tide: .landscapes
            case .eclipse, .orbit, .nebula: .space
            case .fins, .silk, .marble, .petals: .abstract
            case .mesh, .fluted, .bokeh: .light
            case .spheres, .paper, .mosaic: .shapes
            }
        }

        /// Words to find these by, beyond their names.
        var keywords: String {
            switch self {
            case .fins: "blades metal waves"
            case .silk: "fabric cloth folds"
            case .dunes: "sand desert sun"
            case .fluted: "ribbed glass gradient"
            case .aurora: "northern lights night lake stars"
            case .peaks: "mountains forest fog trees nature"
            case .tide: "ocean sea water sunset beach nature"
            case .eclipse: "sun moon stars corona"
            case .orbit: "planet earth sunrise stars"
            case .nebula: "galaxy stars gas"
            case .marble: "stone gold veins"
            case .petals: "flower bloom nature"
            case .mesh: "gradient blur colors soft"
            case .bokeh: "city lights night blur"
            case .spheres: "balls 3d clay"
            case .paper: "cut layers topographic map"
            case .mosaic: "bauhaus geometric tiles retro pattern"
            }
        }
    }

    var id: String
    var name: String
    var kind: Kind
    var shadow: UInt32
    var body: UInt32
    var light: UInt32
    var accent: UInt32
    /// How much film colour silk shows, and how much metal marble has.
    var iridescence: Float = 1
    /// How it's arranged, so two scenes of a kind differ in more than colour.
    var seed: Float = 0

    init(_ kind: Kind, _ key: String, _ name: String, _ shadow: UInt32, _ body: UInt32, _ light: UInt32, _ accent: UInt32, iridescence: Float = 1, seed: Float = 0) {
        id = "\(kind).\(key)"
        (self.name, self.kind, self.shadow, self.body, self.light, self.accent) = (name, kind, shadow, body, light, accent)
        (self.iridescence, self.seed) = (iridescence, seed)
    }
}

/// The library's shelves.
enum SceneCollection: String, CaseIterable, Identifiable {
    case landscapes, space, abstract, light, shapes
    var id: Self { self }

    var title: String {
        switch self {
        case .landscapes: "Landscapes"
        case .space: "Space"
        case .abstract: "Abstract"
        case .light: "Soft Light"
        case .shapes: "Shapes"
        }
    }

    var detail: String {
        switch self {
        case .landscapes: "Mountains, dunes, sea and northern lights"
        case .space: "Eclipses, orbits and nebulas"
        case .abstract: "Metal, silk, marble and petals"
        case .light: "Gradients, ribbed glass and city lights"
        case .shapes: "Paper, tiles and spheres"
        }
    }

    var scenes: [SceneSpec] { SceneSpec.all.filter { $0.kind.collection == self } }
}

extension SceneSpec {
    /// Shown when the chosen one is gone.
    static let standard = all.first { $0.id == SettingsValues().wallpaper }!

    /// The saved choice is an id, so ids never change. Neighbours differ on purpose: a shelf shows them in this order.
    static let all: [SceneSpec] = [
        // Landscapes
        .init(.peaks, "alpenglow", "Alpenglow", 0x1B1730, 0x7A5C8E, 0xF0A98C, 0xFFE3C4),
        .init(.aurora, "borealis", "Borealis", 0x030A16, 0x12304A, 0x3BE8A0, 0x8A5BE0),
        .init(.dunes, "dusk", "Dusk", 0x2A1526, 0xB0604A, 0xF2B58A, 0xFFD9A0),
        .init(.tide, "sundown", "Sundown", 0x14142E, 0x6A4A86, 0xFF9A62, 0xFFDFA0),
        .init(.peaks, "evergreen", "Evergreen", 0x0C1C1A, 0x4F7A74, 0xC3D6CC, 0xF4F3DF, seed: 1),
        .init(.aurora, "solstice", "Solstice", 0x0A0618, 0x2C1C52, 0xC65BE8, 0x4A7BFF, seed: 1),
        .init(.dunes, "moon", "Moonrise", 0x05070F, 0x33435F, 0x7E8FA8, 0xDCE6F2),
        .init(.tide, "pacific", "Pacific", 0x06202E, 0x2C7C96, 0xA9DCD8, 0xFFF3D2, seed: 1),
        .init(.peaks, "bluehour", "Blue Hour", 0x070F22, 0x2B4C80, 0x7FA3CC, 0xE6EEFA, seed: 2),
        .init(.dunes, "sahara", "Sahara", 0x4A2410, 0xD08A3E, 0xF6D79A, 0xFFF0C4, seed: 1),
        .init(.aurora, "polar", "Polar", 0x04101C, 0x0E3B5C, 0x46D8E8, 0x3D7BFF, seed: 2),
        .init(.tide, "lilac", "Lilac Shore", 0x2B2348, 0x8A78B8, 0xF3BFD0, 0xFFE9DC, seed: 2),
        .init(.peaks, "firstsnow", "First Snow", 0x4A5E78, 0x9DB6CC, 0xE4ECF2, 0xFFFFFF, seed: 3),
        .init(.dunes, "rosewater", "Rosewater", 0x4C2338, 0xC77A8C, 0xF5C9C4, 0xFFE9DE, seed: 2),
        .init(.aurora, "rosefall", "Rosefall", 0x0E0712, 0x3A1A3C, 0xFF6F8E, 0xFFB26B, seed: 3),
        .init(.tide, "midnight", "Midnight Swim", 0x02050C, 0x10233F, 0x35577F, 0xD5E4F5, seed: 3),
        .init(.peaks, "emberridge", "Ember Ridge", 0x160608, 0x7C2A22, 0xF07A3C, 0xFFD890, seed: 4),
        .init(.dunes, "mars", "Martian", 0x1E0806, 0x8E3420, 0xD9865A, 0xF6DCC4, seed: 3),
        // Space
        .init(.orbit, "first", "First Orbit", 0x01030A, 0x1F6BD0, 0x9AD4FF, 0xFFF4DE),
        .init(.eclipse, "totality", "Totality", 0x020308, 0x3A5F9C, 0xC4DCFF, 0xFFFFFF),
        .init(.nebula, "orion", "Orion", 0x05040C, 0x5A2A7C, 0xE8567A, 0xFFC898),
        .init(.orbit, "red", "Red Dawn", 0x080204, 0xA83A24, 0xFFA268, 0xFFE8C4, seed: 1),
        .init(.eclipse, "gilded", "Gilded", 0x060302, 0xB3661C, 0xFFCF7A, 0xFFF4D8, seed: 1),
        .init(.nebula, "veil", "Veil", 0x02070E, 0x135A78, 0x3FCFC4, 0xF4C0D8, seed: 1),
        .init(.orbit, "viridian", "Viridian", 0x010806, 0x14866A, 0x8CF0C0, 0xFBFFE0, seed: 2),
        .init(.eclipse, "bloodmoon", "Blood Moon", 0x080102, 0xA81C1C, 0xFF7A4E, 0xFFD9B8, seed: 2),
        .init(.nebula, "carina", "Carina", 0x0A0503, 0x8A3E1C, 0xF0A03C, 0x7FD6E8, seed: 2),
        .init(.orbit, "ganymede", "Ganymede", 0x05030C, 0x6248B8, 0xD0B4FF, 0xFFE6F0, seed: 3),
        .init(.eclipse, "violet", "Violet Hour", 0x05020C, 0x6A34C0, 0xE09CFF, 0xFFF0FF, seed: 3),
        .init(.nebula, "deepfield", "Deep Field", 0x020309, 0x1E2C6E, 0x5C7CF0, 0xE8E4FF, seed: 3),
        // Abstract
        .init(.fins, "steel", "Steel", 0x03080F, 0x34618A, 0xBFD6E6, 0xEAF6FF),
        .init(.petals, "dahlia", "Dahlia", 0x2A0716, 0xC2284E, 0xFF9A86, 0xFFE0CC),
        .init(.silk, "oil", "Oil", 0x040405, 0x4A4C52, 0xF1F2F6, 0xFFFFFF),
        .init(.marble, "nero", "Nero", 0x060607, 0x1E1F23, 0x8E9096, 0xE9BE6E),
        .init(.fins, "ember", "Ember", 0x120302, 0xA32E12, 0xFFB37A, 0xFFE9D2),
        .init(.petals, "lotus", "Lotus", 0x3A2A4E, 0xD79ABC, 0xFFF0EE, 0xFFFFFF, seed: 1),
        .init(.silk, "moss", "Moss", 0x050905, 0x4B6B3C, 0xE6EFC2, 0xD8E8A0, iridescence: 0.35),
        .init(.marble, "carrara", "Carrara", 0xC9CCD2, 0xF4F3F0, 0x8D939E, 0xC9A25C, seed: 1),
        .init(.fins, "graphite", "Graphite", 0x050505, 0x3F4042, 0xC9C8C4, 0xFFFFFF),
        .init(.petals, "iris", "Iris", 0x0C0A2E, 0x4A3FC0, 0xB6A8FF, 0xF2E8FF, seed: 2),
        .init(.silk, "garnet", "Garnet", 0x0A0204, 0x7C1A2C, 0xFFC9B8, 0xFFB0A0, iridescence: 0.3),
        .init(.marble, "malachite", "Malachite", 0x04231C, 0x0F6B50, 0x7FD0A4, 0xF0D088, seed: 2),
        .init(.fins, "orchid", "Orchid", 0x10041C, 0x7A3A9E, 0xF3B8E4, 0xFFE8FA, seed: 1),
        .init(.petals, "nightbloom", "Nightbloom", 0x03090F, 0x0F4A5C, 0x5CC8C0, 0xE8FFF4, seed: 3),
        .init(.silk, "midnight", "Midnight", 0x02040C, 0x24407E, 0xC4D6FF, 0x9CC0FF, iridescence: 0.45, seed: 1),
        .init(.marble, "lapis", "Lapis", 0x060E34, 0x1C3E9A, 0x7C9CE0, 0xF2CC7C, seed: 3),
        .init(.fins, "jade", "Jade", 0x02100C, 0x1E7A5E, 0xB8EBCB, 0xEFFFF2, seed: 2),
        .init(.silk, "champagne", "Champagne", 0x1E140A, 0xA8835A, 0xFFF0D4, 0xFFE2B8, iridescence: 0.3, seed: 2),
        .init(.marble, "rose", "Rose Quartz", 0xC98C94, 0xF3CFCB, 0xFFF4F0, 0xD9A066, seed: 4),
        .init(.fins, "sandstone", "Sandstone", 0x2A170C, 0xB98052, 0xFBE3C0, 0xFFF6E4, seed: 3),
        // Soft Light
        .init(.mesh, "daybreak", "Daybreak", 0x5B7FD6, 0xF7B5A0, 0xFDE3B8, 0xEE7F92),
        .init(.fluted, "lagoon", "Lagoon", 0x041418, 0x0E6E78, 0xE9A26B, 0xF3EBD6),
        .init(.bokeh, "city", "City Lights", 0x05060E, 0xFF9A3C, 0xFF5A4A, 0x5AA8FF),
        .init(.mesh, "haze", "Lavender Haze", 0x6C5CC8, 0xB9A4F0, 0xF6C8E4, 0x86B8F8, seed: 1),
        .init(.fluted, "signal", "Signal", 0x0B0A10, 0xD8331F, 0x20356E, 0xFFC08A),
        .init(.mesh, "sherbet", "Sherbet", 0xFF8A5C, 0xFFC46B, 0xFF6F91, 0xFFE9C0, seed: 2),
        .init(.bokeh, "fireflies", "Fireflies", 0x04100A, 0xB8E05A, 0xF6D860, 0x4FB890, seed: 1),
        .init(.fluted, "aura", "Aura", 0x120A2A, 0x6A3CE0, 0xFF7AB0, 0xFFD6B0, seed: 1),
        .init(.mesh, "deepwater", "Deep Water", 0x041428, 0x0C4C80, 0x18A0A8, 0x0A2458, seed: 3),
        .init(.bokeh, "harbor", "Harbor", 0x030A14, 0x3C9CFF, 0x4CE0D8, 0xFFC87A, seed: 2),
        .init(.fluted, "citrus", "Citrus", 0x3A2408, 0xF2A81E, 0xC8D84A, 0xFFF4C0, seed: 2),
        .init(.mesh, "mint", "Mint", 0x3FA796, 0xA8E6CF, 0xEAF9D9, 0x7FD0E0, seed: 4),
        .init(.bokeh, "boulevard", "Boulevard", 0x0E040C, 0xFF5C9A, 0xB070FF, 0xFFD0A0, seed: 3),
        .init(.fluted, "smoke", "Smoke", 0x08090B, 0x5A6068, 0xB4B8BC, 0xF4F2EE, seed: 3),
        .init(.mesh, "afterglow", "Afterglow", 0x1C1038, 0x8C2C78, 0xF0643C, 0x3C2A8C, seed: 5),
        // Shapes
        .init(.paper, "canyon", "Canyon", 0x4A1A1C, 0xC2512E, 0xF0A25A, 0xFBE2B4),
        .init(.spheres, "clay", "Clay", 0xD9B9A0, 0xE88E68, 0xF4E4D2, 0x5B7C8E),
        .init(.mosaic, "bauhaus", "Bauhaus", 0xF0E6D2, 0xD8442C, 0x1F4E8C, 0xF0B030),
        .init(.paper, "reef", "Reef", 0x062A44, 0x0F7890, 0x6CCAB8, 0xFBE6C0, seed: 1),
        .init(.spheres, "obsidian", "Obsidian", 0x101216, 0x33373F, 0x5A606C, 0xD8A24E, seed: 1),
        .init(.mosaic, "seaside", "Seaside", 0xF6F0E2, 0x2E8C98, 0xF2A488, 0x18465C, seed: 1),
        .init(.paper, "forestfloor", "Forest Floor", 0x0E2418, 0x2F6A44, 0x9CBC6A, 0xF0EBC0, seed: 2),
        .init(.spheres, "candy", "Candy", 0xF7C6D4, 0xFF7E9E, 0xFFE08A, 0x7CC8F0, seed: 2),
        .init(.mosaic, "nocturne", "Nocturne", 0x12142A, 0x3C3F7C, 0xE08A5C, 0xE8DCC8, seed: 2),
        .init(.paper, "blush", "Blush", 0xA8506A, 0xE896A0, 0xF8C8BE, 0xFFF2E6, seed: 3),
        .init(.spheres, "pearl", "Pearl", 0xC8D0DC, 0xE4E8F0, 0xF8F6F2, 0xB8C4E0, seed: 3),
        .init(.mosaic, "olive", "Olive Grove", 0xEDE6CC, 0x6E7A3A, 0xC8683C, 0x2C3A2A, seed: 3),
        .init(.paper, "ink", "Ink", 0x080A12, 0x26304A, 0x6A7C9C, 0xE4E8EC, seed: 4),
    ]
}
