import AppKit

/// Mirrors the chosen wallpaper into macOS as a still, so the login area, Mission Control and
/// the moments before Overture starts all match. Only used when the user turns it on.
@MainActor
enum SystemWallpaper {
    private static let key = "originalWallpapers"

    static func apply(_ choice: @escaping (NSScreen) -> Wallpaper) {
        remember()
        for screen in NSScreen.screens {
            let wallpaper = choice(screen), size = screen.pixelSize
            let name = "\(wallpaper.id)-\(Int(size.width))x\(Int(size.height)).heic"
            let file = Folders.stills.appending(path: name)
            Task {
                if !FileManager.default.fileExists(atPath: file.path) {
                    let made = await Task.detached { () -> Bool in
                        guard let image = await WallpaperLibrary.still(wallpaper, size: size) else { return false }
                        return ImageLoader.write(image, to: file)
                    }.value
                    guard made else { return }
                }
                do {
                    try NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [
                        .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true,
                    ])
                } catch { log.error("Setting system wallpaper: \(error)") }
            }
        }
    }

    private static func remember() {
        guard UserDefaults.standard.dictionary(forKey: key) == nil else { return }
        var originals: [String: String] = [:]
        for screen in NSScreen.screens { originals[screen.uuid] = NSWorkspace.shared.desktopImageURL(for: screen)?.path }
        UserDefaults.standard.set(originals, forKey: key)
    }

    static func restore() {
        guard let originals = UserDefaults.standard.dictionary(forKey: key) as? [String: String] else { return }
        for screen in NSScreen.screens {
            guard let path = originals[screen.uuid] else { continue }
            try? NSWorkspace.shared.setDesktopImageURL(URL(filePath: path), for: screen, options: [:])
        }
        UserDefaults.standard.removeObject(forKey: key)
    }
}
