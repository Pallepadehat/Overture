import Foundation

/// macOS's record of the chosen wallpaper. The format is private, so the user's own choice is
/// kept as the whole original file and put back exactly, Aerials included.
struct WallpaperIndex {
    var file = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    var backup = Folders.support.appending(path: "Original wallpaper.plist")

    var hasBackup: Bool { FileManager.default.fileExists(atPath: backup.path) }

    private func read() throws -> [String: Any] {
        guard let index = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return index
    }

    /// Whether every space and display shows `provider`. False once another wallpaper is picked in System Settings.
    func isSelected(_ provider: String) -> Bool {
        guard let index = try? read(), (index["Displays"] as? [String: Any])?.isEmpty != false, (index["Spaces"] as? [String: Any])?.isEmpty != false,
              let desktop = (index["AllSpacesAndDisplays"] as? [String: Any])?["Desktop"] as? [String: Any],
              let choices = (desktop["Content"] as? [String: Any])?["Choices"] as? [[String: Any]] else { return false }
        return choices.first?["Provider"] as? String == provider
    }

    /// Uses `provider` as the wallpaper everywhere, and leaves the screen saver alone.
    func select(_ provider: String, choice: String) throws {
        var index = try read()
        try Data(contentsOf: file).write(to: backup, options: .atomic)
        let options = try PropertyListSerialization.data(fromPropertyList: ["values": [String: Any]()], format: .binary, options: 0)
        let desktop: [String: Any] = [
            "Content": ["Choices": [["Configuration": Data(choice.utf8), "Files": [Any](), "Provider": provider]],
                        "EncodedOptionValues": options, "Shuffle": "$null"] as [String: Any],
            "LastSet": Date.now, "LastUse": Date.now,
        ]
        for key in ["AllSpacesAndDisplays", "SystemDefault"] {
            let old = index[key] as? [String: Any]
            // "Linked" is a wallpaper that is its own screen saver.
            if let idle = old?["Idle"] ?? old?["Linked"] ?? (index["AllSpacesAndDisplays"] as? [String: Any])?["Idle"] {
                index[key] = ["Type": "individual", "Desktop": desktop, "Idle": idle] as [String: Any]
            } else {
                index[key] = ["Type": "linked", "Linked": desktop, "Desktop": desktop] as [String: Any]
            }
        }
        // A choice for one display or space would win over this one.
        index["Displays"] = [String: Any]()
        index["Spaces"] = [String: Any]()
        try PropertyListSerialization.data(fromPropertyList: index, format: .binary, options: 0).write(to: file, options: .atomic)
    }

    /// Returns whether macOS has something new to read. Leaves a wallpaper picked since then alone.
    func restore(replacing provider: String) throws -> Bool {
        guard hasBackup else { return false }
        let isOurs = isSelected(provider)
        if isOurs { try Data(contentsOf: backup).write(to: file, options: .atomic) }
        try FileManager.default.removeItem(at: backup)
        return isOurs
    }
}
