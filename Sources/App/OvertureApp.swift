import AppKit
import SwiftUI

@main
@MainActor
enum Overture {
    static func main() {
        let app = NSApplication.shared, delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private lazy var settings = SettingsWindowController(model: model)
    private lazy var library = LibraryWindowController(model: model)
    private lazy var setup = SetupWindowController(model: model)
    private static var isTesting: Bool { ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !Self.isTesting else { return }
        NSApp.mainMenu = Self.menu()
        model.showSettings = { [weak self] in self?.settings.show($0) }
        model.openLibrary = { [weak self] in self?.library.show() }
        model.openSetup = { [weak self] in self?.setup.show() }
        var needsSetup = !model.preferences.isTemporary && !UserDefaults.standard.bool(forKey: "hasLaunched")
        #if DEBUG
        if CommandLine.arguments.contains("--setup") { needsSetup = true; model.preferences.startOver() }
        #endif
        if needsSetup, !model.preferences.hasSaved { model.preferences.startOver() }
        model.start()
        if needsSetup { setup.show() }
        #if DEBUG
        runArguments()
        #endif
    }

    /// Text fields only get copy, paste and undo from a menu, even one that is rarely seen.
    private static func menu() -> NSMenu {
        func submenu(_ title: String, _ items: [(String, Selector, String)]) -> NSMenuItem {
            let menu = NSMenu(title: title), item = NSMenuItem()
            for (name, action, key) in items { menu.addItem(withTitle: name, action: action, keyEquivalent: key) }
            item.submenu = menu
            return item
        }
        let main = NSMenu()
        main.addItem(submenu("Overture", [("Settings…", #selector(openSettings), ","), ("Wallpaper Library", #selector(openLibrary), "l"), ("Hide Overture", #selector(NSApplication.hide(_:)), "h"), ("Quit Overture", #selector(NSApplication.terminate(_:)), "q")]))
        main.addItem(submenu("Edit", [("Undo", Selector(("undo:")), "z"), ("Redo", Selector(("redo:")), "Z"), ("Cut", #selector(NSText.cut(_:)), "x"),
                                      ("Copy", #selector(NSText.copy(_:)), "c"), ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")]))
        main.addItem(submenu("Window", [("Close", #selector(NSWindow.performClose(_:)), "w"), ("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")]))
        return main
    }

    @objc private func openSettings() { settings.show() }
    @objc private func openLibrary() { library.show() }

    #if DEBUG
    /// Lets a build be checked from the command line. See the README.
    private func runArguments() {
        let arguments = CommandLine.arguments
        func value(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        if arguments.contains("--demo") { model.nowPlaying.startDemo() }
        if arguments.contains("--art") { model.preferences.values.lockExpanded = true }
        if arguments.contains("--no-art") { model.preferences.values.lockExpanded = false }
        if arguments.contains("--library") { library.show(value("--library").flatMap(LibraryFilter.init(name:))) }
        if let name = value("--settings") { settings.show(SettingsSection(rawValue: name)) }
        if let style = value("--floating").flatMap(FloatingStyle.init(rawValue:)) {
            model.preferences.values.floatingStyle = style
            model.preferences.values.floatingPlayer = true
        }
        if let width = value("--width").flatMap(Double.init) { model.preferences.values.floatingWidth = width }
        if arguments.contains("--menu") { Task { try? await Task.sleep(for: .seconds(1)); model.players.toggleMenu() } }
        if arguments.contains("--find") {
            Task {
                model.players.search()
                try? await Task.sleep(for: .seconds(1.5))
                print("typing goes to:", NSApp.keyWindow.map { "\(type(of: $0)) \(type(of: $0.firstResponder!))" } ?? "another app")
                fflush(stdout)
            }
        }
        if arguments.contains("--play-first") {
            Task {
                try? await Task.sleep(for: .seconds(3))
                if let hit = model.search.results.first(where: { if case .catalog = $0 { true } else { false } }) { model.search.open(hit) }
            }
        }
        if arguments.contains("--as-locked") { model.lock.presentAsLocked() }
        if arguments.contains("--preview") { model.lock.togglePreview() }
        if let file = value("--import") { model.importFiles([URL(filePath: file)], for: nil) }
        if arguments.contains("--then-art") { Task { try? await Task.sleep(for: .seconds(5)); model.preferences.values.lockExpanded = true } }
    }
    #endif

    /// Opening the app again, from Finder or Spotlight, brings up its window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if UserDefaults.standard.bool(forKey: "hasLaunched") || model.preferences.isTemporary { library.show() } else { setup.show() }
        return true
    }
    func applicationWillTerminate(_ notification: Notification) { if !Self.isTesting { model.stop() } }
}
