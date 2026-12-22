import AppKit

/// Knows when someone is at the desktop itself, rather than working in an app.
@MainActor
final class DesktopFocus {
    var onChange: (() -> Void)?
    /// Displays with nothing open on them, while Finder is in front.
    private(set) var idle: Set<CGDirectDisplayID> = []
    private var timer: Timer?
    var isPaused = false { didSet { if isPaused != oldValue { check() } } }

    func start() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didHideApplicationNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        }
        check()
    }

    private func check() {
        let atDesktop = !isPaused && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
        var next: Set<CGDirectDisplayID> = []
        if atDesktop {
            let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            next = Set(NSScreen.screens.map(\.displayID).filter { !Self.isCovered(CGDisplayBounds($0), by: windows) })
        }
        // Windows open and close without telling anyone, so look now and then, but only at the desktop.
        if atDesktop, timer == nil {
            timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
            timer?.tolerance = 0.3
        } else if !atDesktop {
            timer?.invalidate()
            timer = nil
        }
        guard next != idle else { return }
        idle = next
        onChange?()
    }

    /// Ordinary windows are on layer 0. Menus, the Dock and Overture's own players sit above it.
    nonisolated static func isCovered(_ display: CGRect, by windows: [[String: Any]]) -> Bool {
        windows.contains { window in
            guard window[kCGWindowLayer as String] as? Int == 0, window[kCGWindowAlpha as String] as? Double ?? 1 > 0,
                  window[kCGWindowOwnerName as String] as? String != "WindowManager",
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return false }
            let shown = frame.intersection(display)
            return shown.width > 60 && shown.height > 60
        }
    }
}
