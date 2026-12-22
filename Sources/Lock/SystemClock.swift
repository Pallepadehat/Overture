import Foundation

/// macOS draws its own large clock on the lock screen, in the same place as Overture's. This is
/// the "Show large clock" menu in System Settings set to Never, put back as it was afterwards.
///
/// That menu is two settings: one for while the password field is ready, and the screen saver's,
/// which the lock screen also goes by once it has been left alone for ten seconds.
enum SystemClock {
    private struct Setting {
        var key: String, domain: String, host: CFString
        var saved: String { "original.\(key)" }
        var value: Bool? {
            get { CFPreferencesCopyValue(key as CFString, domain as CFString, kCFPreferencesCurrentUser, host) as? Bool }
            nonmutating set {
                CFPreferencesSetValue(key as CFString, newValue.map { $0 ? kCFBooleanTrue : kCFBooleanFalse }, domain as CFString, kCFPreferencesCurrentUser, host)
                CFPreferencesSynchronize(domain as CFString, kCFPreferencesCurrentUser, host)
            }
        }
    }
    private static let settings = [
        Setting(key: "UsesLargeDateTime", domain: "com.apple.loginwindow", host: kCFPreferencesAnyHost),
        Setting(key: "showClock", domain: "com.apple.screensaver", host: kCFPreferencesCurrentHost),
    ]

    static func setHidden(_ hidden: Bool) {
        let store = UserDefaults.standard
        for setting in settings {
            let saved = store.string(forKey: setting.saved)
            if hidden, saved == nil {
                store.set(setting.value.map { $0 ? "on" : "off" } ?? "unset", forKey: setting.saved)
                setting.value = false
            } else if !hidden, let saved {
                setting.value = saved == "unset" ? nil : saved == "on"
                store.removeObject(forKey: setting.saved)
            }
        }
    }
}
