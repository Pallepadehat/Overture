import Foundation

/// What Overture tells its wallpaper extension, through a file both can read.
struct LiveWallpaper: Codable, Equatable {
    struct Display: Codable, Equatable {
        /// The layer in Overture that shows the picture. Gone once Overture quits.
        var context: UInt32
        /// Shown beneath it, in the same folder.
        var still: String?
    }
    /// By display number.
    var displays: [String: Display] = [:]

    static let extensionID = "dev.patrickjak.overture.WallpaperExtension"
    static let choice = "overture"
    static let changed = "dev.patrickjak.overture.wallpaper.changed"

    /// The extension's own home is its sandbox, so this asks for the real one.
    static let folder = URL(filePath: String(cString: getpwuid(getuid()).pointee.pw_dir))
        .appending(path: "Library/Application Support/Overture/Lock")
    private static let file = folder.appending(path: "live.json")

    static func load() -> LiveWallpaper {
        (try? JSONDecoder().decode(LiveWallpaper.self, from: Data(contentsOf: file))) ?? LiveWallpaper()
    }

    func save() throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: Self.file, options: .atomic)
        CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), .init(Self.changed as CFString), nil, nil, true)
    }
}
