import Foundation

/// macOS draws its own large clock on the lock screen, in the same place as Overture's. This is
/// the "Show large clock" switch in System Settings, put back as it was afterwards.
enum SystemClock {
    private static let key = "UsesLargeDateTime" as CFString, domain = "com.apple.loginwindow" as CFString
    private static let saved = "originalLargeClock"

    static func setHidden(_ hidden: Bool) {
        let store = UserDefaults.standard, isHidden = store.string(forKey: saved) != nil
        guard hidden != isHidden else { return }
        if hidden {
            let current = CFPreferencesCopyAppValue(key, domain) as? Bool
            store.set(current.map { $0 ? "on" : "off" } ?? "unset", forKey: saved)
            CFPreferencesSetAppValue(key, kCFBooleanFalse, domain)
        } else {
            let value: CFBoolean? = switch store.string(forKey: saved) { case "on": kCFBooleanTrue; case "off": kCFBooleanFalse; default: nil }
            CFPreferencesSetAppValue(key, value, domain)
            store.removeObject(forKey: saved)
        }
        CFPreferencesAppSynchronize(domain)
    }
}
