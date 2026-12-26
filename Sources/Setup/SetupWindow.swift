import AppKit
import SwiftUI

/// The parts of Overture someone can want or not. Setup asks about each one.
enum Feature: String, CaseIterable, Identifiable {
    case desktop, lock, island, menuBar, dock, floating
    var id: Self { self }

    var title: String {
        switch self {
        case .desktop: "Live wallpaper"
        case .lock: "Lock screen"
        case .island: "Dynamic Island"
        case .menuBar: "Menu bar song"
        case .dock: "Dock player"
        case .floating: "Floating player"
        }
    }

    var detail: String {
        switch self {
        case .desktop: "Moves behind your windows"
        case .lock: "Clock, music and lyrics"
        case .island: "Your song, always in view"
        case .menuBar: "What’s playing, up top"
        case .dock: "Controls beside your apps"
        case .floating: "Big cover, anywhere"
        }
    }

    var setting: WritableKeyPath<SettingsValues, Bool> {
        switch self {
        case .desktop: \.desktopEnabled
        case .lock: \.lockEnabled
        case .island: \.island
        case .menuBar: \.menuBarPlayer
        case .dock: \.dockPlayer
        case .floating: \.floatingPlayer
        }
    }

    var showsWallpaper: Bool { self == .desktop || self == .lock }
    var showsMusic: Bool { self != .desktop }
}

extension SettingsValues {
    /// How a new Mac starts: with nothing on, so nothing happens and no permission is asked for
    /// until someone has said what they want.
    static var beforeSetup: SettingsValues {
        var v = SettingsValues()
        v.features = []
        v.reactive = false
        return v
    }

    var features: Set<Feature> {
        get { Set(Feature.allCases.filter { self[keyPath: $0.setting] && (mediaEnabled || $0.showsWallpaper) }) }
        set {
            for feature in Feature.allCases { self[keyPath: feature.setting] = newValue.contains(feature) }
            mediaEnabled = newValue.contains(where: \.showsMusic)
        }
    }
}

@MainActor @Observable
final class Setup {
    enum Step: Int { case features, wallpaper, extras }
    private let model: AppModel
    var step = Step.features
    var isGoingBack = false
    /// Nothing is turned on while still choosing.
    var chosen: Set<Feature>
    @ObservationIgnored var onDone: () -> Void = {}

    init(model: AppModel) {
        self.model = model
        chosen = model.preferences.values.features
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--setup"), i + 1 < CommandLine.arguments.count, let start = Int(CommandLine.arguments[i + 1]) {
            chosen = [.desktop, .lock, .island]
            step = Step(rawValue: start) ?? .features
        }
        #endif
    }

    /// Only what matters for what was chosen.
    var steps: [Step] { chosen.contains(where: \.showsWallpaper) ? [.features, .wallpaper, .extras] : [.features, .extras] }
    var place: Int { steps.firstIndex(of: step) ?? 0 }
    var isLast: Bool { step == steps.last }

    func next() {
        if step == .features { apply() }
        guard !isLast else { onDone(); return }
        isGoingBack = false
        withAnimation(.smooth(duration: 0.45)) { step = steps[place + 1] }
    }

    func back() {
        guard place > 0 else { return }
        isGoingBack = true
        withAnimation(.smooth(duration: 0.45)) { step = steps[place - 1] }
    }

    func apply() { if model.preferences.values.features != chosen { model.preferences.values.features = chosen } }
}

@MainActor
final class SetupWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private var window: NSWindow?
    private var setup: Setup?

    init(model: AppModel) { self.model = model }

    func show() {
        let window = window ?? make()
        self.window = window
        AppWindows.present(window)
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Set Up Overture"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(red: 0.045, green: 0.047, blue: 0.055, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.delegate = self
        window.center()
        let setup = Setup(model: model)
        setup.onDone = { [weak self] in
            self?.window?.close()
            // Shows where everything lives from now on.
            Task { try? await Task.sleep(for: .milliseconds(350)); self?.model.players.toggleMenu() }
        }
        self.setup = setup
        let host = NSHostingView(rootView: SetupView().environment(model).environment(setup).environment(\.colorScheme, .dark))
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    /// Closing early keeps what was chosen so far, and doesn't ask again.
    func windowWillClose(_ notification: Notification) {
        AppWindows.closing(notification)
        setup?.apply()
        if !model.preferences.isTemporary { UserDefaults.standard.set(true, forKey: "hasLaunched") }
        window?.delegate = nil
        window?.contentView = nil
        window = nil
        setup = nil
    }
}
