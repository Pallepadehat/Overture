import AppKit
import ApplicationServices

/// Plays any song in the Apple Music catalogue, in the Music app.
///
/// Music has no command for this: AppleScript only reaches songs already in the library. So the
/// song's page is opened behind whatever is in front, and the page's own play button is pressed.
/// That takes the Accessibility permission.
enum CatalogPlayer {
    enum Outcome { case playing, needsPermission, notFound }

    static func play(title: String, page: URL) async -> Outcome {
        let ask = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        guard AXIsProcessTrustedWithOptions(ask) else { return .needsPermission }
        guard var parts = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return .notFound }
        parts.scheme = "music"
        guard let url = parts.url else { return .notFound }

        let before = NSRunningApplication.runningApplications(withBundleIdentifier: Player.music.bundleID).first
        let wasOutOfSight = before == nil || before?.isHidden == true
        let quiet = NSWorkspace.OpenConfiguration()
        quiet.activates = false
        guard let app = try? await NSWorkspace.shared.open(url, configuration: quiet) else { return .notFound }
        let found = await Task.detached(priority: .userInitiated) { press(title, in: app.processIdentifier, for: before == nil ? 20 : 9) }.value
        if found, wasOutOfSight { app.hide() }
        return found ? .playing : .notFound
    }

    private static func press(_ title: String, in pid: pid_t, for limit: TimeInterval) -> Bool {
        // Music doesn't answer while it loads a page. Give up quickly and ask again.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.4)
        let app = AXUIElementCreateApplication(pid), end = Date(timeIntervalSinceNow: limit)
        while Date() < end {
            Thread.sleep(forTimeInterval: 0.2)
            for window in elements(app, kAXWindowsAttribute) {
                guard let table = find("trackTable", in: window) else { continue }
                // Only the song the link points at has a play button, the one without a name of its own.
                for row in elements(table, kAXRowsAttribute) {
                    let parts = descendants(row)
                    guard let button = parts.first(where: { text($0, kAXRoleAttribute) == kAXButtonRole && text($0, kAXIdentifierAttribute).isEmpty }),
                          parts.contains(where: { text($0, kAXRoleAttribute) == kAXStaticTextRole && isSame(text($0, kAXValueAttribute), title) }) else { continue }
                    if AXUIElementPerformAction(button, kAXPressAction as CFString) == .success { return true }
                }
            }
        }
        return false
    }

    /// The page and the search don't always write a title the same way.
    static func isSame(_ a: String, _ b: String) -> Bool {
        let a = TrackMatch.normalized(a), b = TrackMatch.normalized(b)
        return !a.isEmpty && !b.isEmpty && (a == b || a.hasPrefix(b) || b.hasPrefix(a))
    }

    private static func find(_ id: String, in element: AXUIElement, depth: Int = 0) -> AXUIElement? {
        if text(element, kAXIdentifierAttribute) == id { return element }
        guard depth < 5, text(element, kAXRoleAttribute) != kAXOutlineRole else { return nil }
        for child in elements(element, kAXChildrenAttribute) { if let match = find(id, in: child, depth: depth + 1) { return match } }
        return nil
    }

    private static func descendants(_ element: AXUIElement) -> [AXUIElement] {
        elements(element, kAXChildrenAttribute).flatMap { [$0] + descendants($0) }
    }

    private static func value(_ element: AXUIElement, _ key: String) -> AnyObject? {
        var value: AnyObject?
        AXUIElementCopyAttributeValue(element, key as CFString, &value)
        return value
    }
    private static func elements(_ element: AXUIElement, _ key: String) -> [AXUIElement] { value(element, key) as? [AXUIElement] ?? [] }
    private static func text(_ element: AXUIElement, _ key: String) -> String { value(element, key) as? String ?? "" }
}
