import AppKit

/// Puts Overture's picture in the macOS wallpaper itself, which is what the lock screen draws
/// behind the clock, the profile picture and the password field.
///
/// The login screen is one solid window, so nothing can be slipped between its wallpaper and its
/// controls. Instead a small extension, run by macOS, shows a layer that lives here. It stays the
/// chosen wallpaper while Overture runs, so locking has nothing to switch and nothing flashes.
@MainActor
final class LockWallpaper {
    @MainActor private final class Display {
        let view: BackdropView
        let context: NSObject
        let id: UInt32
        var stillFor: String?
        init?(_ screen: NSScreen) {
            guard let type = NSClassFromString("CAContext") as AnyObject?,
                  let context = type.perform(NSSelectorFromString("remoteContextWithOptions:"), with: [String: Any]())?.takeUnretainedValue() as? NSObject,
                  let id = context.value(forKey: "contextId") as? UInt32, id != 0 else { return nil }
            view = BackdropView(frame: CGRect(origin: .zero, size: screen.frame.size))
            view.detachedScreen = screen
            context.setValue(view.layer, forKey: "layer")
            self.context = context
            self.id = id
        }
        func end() { view.clear(); context.perform(NSSelectorFromString("invalidate")) }
    }

    private let index = WallpaperIndex()
    private var displays: [String: Display] = [:]
    private var published = LiveWallpaper()
    private var saved: LiveWallpaper?
    private(set) var isOn = false

    /// The view to draw into for a display's lock screen, if macOS is showing ours.
    func view(for display: String) -> BackdropView? { isSelected ? displays[display]?.view : nil }
    private var isSelected = false
    /// The user may have picked another wallpaper in System Settings since.
    func check() { isSelected = isOn && (isSwitching || index.isSelected(LiveWallpaper.extensionID)) }
    private var isSwitching = false

    func update(isOn: Bool, wallpaper: (String) -> Wallpaper) {
        guard isOn, NSClassFromString("CAContext") != nil else { if self.isOn { stop() }; return }
        let screens = NSScreen.screens
        for (id, display) in displays where !screens.contains(where: { $0.uuid == id }) { display.end(); displays[id] = nil }
        for screen in screens {
            guard let display = displays[screen.uuid] ?? Display(screen) else { continue }
            displays[screen.uuid] = display
            if display.view.frame.size != screen.frame.size {
                display.view.detachedScreen = screen
                display.view.frame.size = screen.frame.size
                display.view.arrangeDetached()
            }
            makeStill(wallpaper(screen.uuid), for: screen, display)
        }
        publish()
        if !self.isOn { self.isOn = true; begin() }
    }

    private func makeStill(_ wallpaper: Wallpaper, for screen: NSScreen, _ display: Display) {
        let size = screen.pixelSize, name = "\(wallpaper.id)-\(Int(size.width))x\(Int(size.height)).heic"
        guard display.stillFor != name else { return }
        display.stillFor = name
        let source = Folders.stills.appending(path: name), target = LiveWallpaper.folder.appending(path: name)
        Task {
            let made = await Task.detached { () -> Bool in
                let files = FileManager.default
                if files.fileExists(atPath: target.path) { return true }
                try? files.createDirectory(at: LiveWallpaper.folder, withIntermediateDirectories: true)
                if !files.fileExists(atPath: source.path) {
                    guard let image = await WallpaperLibrary.still(wallpaper, size: size), ImageLoader.write(image, to: source) else { return false }
                }
                return (try? files.copyItem(at: source, to: target)) != nil
            }.value
            guard made, display.stillFor == name else { return }
            published.displays[String(screen.displayID)] = .init(context: display.id, still: name)
            publish()
            tidy()
        }
    }

    /// Only the stills in use are kept here.
    private func tidy() {
        let used = Set(displays.values.compactMap(\.stillFor))
        for file in (try? FileManager.default.contentsOfDirectory(at: LiveWallpaper.folder, includingPropertiesForKeys: nil)) ?? []
        where file.pathExtension == "heic" && !used.contains(file.lastPathComponent) { try? FileManager.default.removeItem(at: file) }
    }

    private func publish() {
        var next = LiveWallpaper()
        for screen in NSScreen.screens {
            guard let display = displays[screen.uuid] else { continue }
            let id = String(screen.displayID)
            next.displays[id] = .init(context: display.id, still: published.displays[id]?.still)
        }
        guard next != published || saved != next else { return }
        published = next
        do { try next.save(); saved = next } catch { log.error("Couldn't reach the wallpaper extension: \(error)") }
    }

    private func begin() {
        if index.isSelected(LiveWallpaper.extensionID) { check(); return }
        isSwitching = true
        Task {
            defer { isSwitching = false; check() }
            await Self.run("/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister", ["-f", Bundle.main.bundlePath])
            guard isOn else { return }
            do {
                try index.select(LiveWallpaper.extensionID, choice: LiveWallpaper.choice)
                await Self.run("/usr/bin/killall", ["WallpaperAgent"])
            } catch { log.error("Couldn't become the wallpaper: \(error)") }
        }
    }

    /// Puts the user's own wallpaper back. Waits, because the app may be about to quit.
    func stop() {
        guard isOn else { return }
        isOn = false
        isSelected = false
        displays.values.forEach { $0.end() }
        displays.removeAll()
        do { if try index.restore(replacing: LiveWallpaper.extensionID) { Self.start("/usr/bin/killall", ["WallpaperAgent"])?.waitUntilExit() } }
        catch { log.error("Couldn't restore the wallpaper: \(error)") }
    }

    @discardableResult
    private nonisolated static func start(_ path: String, _ arguments: [String]) -> Process? {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { log.error("\(path): \(error)"); return nil }
        return process
    }
    private nonisolated static func run(_ path: String, _ arguments: [String]) async {
        await Task.detached { start(path, arguments)?.waitUntilExit() }.value
    }
}
