import AppKit
import SwiftUI

@main
struct OvertureApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("Overture", systemImage: "circle.lefthalf.filled.inverse") {
            MenuPanel(openSettings: delegate.showSettings).environment(delegate.model)
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private lazy var settings = SettingsWindowController(model: model)
    private static var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isTesting else { return }
        model.start()
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "hasLaunched") {
            defaults.set(true, forKey: "hasLaunched")
            settings.show()
        }
        #if DEBUG
        // Lets a build be checked from the command line: --settings media, --preview.
        let arguments = CommandLine.arguments
        if let i = arguments.firstIndex(of: "--settings") {
            settings.show(arguments.dropFirst(i + 1).first.flatMap(SettingsSection.init(rawValue:)))
        }
        if arguments.contains("--preview") { model.lock.togglePreview() }
        #endif
    }

    /// Opening the app again, from Finder or Spotlight, brings up its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool { showSettings(); return true }
    func applicationWillTerminate(_ notification: Notification) { if !Self.isTesting { model.stop() } }

    func showSettings() { settings.show() }
}
