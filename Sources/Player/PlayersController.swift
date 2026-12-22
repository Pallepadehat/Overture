import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Puts the players where they belong on every display, and takes them away again.
@MainActor
final class PlayersController {
    private let model: AppModel
    private var menuBar: MenuBarController?
    private var islands: [String: (panel: PlayerPanel, notch: NotchGeometry)] = [:]
    private var dock: (panel: PlayerPanel, geometry: DockGeometry)?
    private var floating: PlayerPanel?
    private var clicks: Any?
    private let hotKey = HotKey()
    private static let originKey = "floatingPlayerTopLeft"

    init(model: AppModel) { self.model = model }

    func start() {
        menuBar = MenuBarController(model: model)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        // A Dock that hid or moved shows up as a change of space at the latest.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        NotificationCenter.default.addObserver(forName: .closePlayers, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuBar?.close() }
        }
        // Clicks in other apps close whatever is open. This sees where, never what.
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.menuBar?.contains(NSEvent.mouseLocation) != true else { return }
                NotificationCenter.default.post(name: .closePlayers, object: nil)
            }
        }
        hotKey.action = { [weak self] in self?.search() }
        update()
    }

    func update() {
        let v = model.preferences.values
        updateIslands(v)
        updateDock(v)
        updateFloating(v)
        hotKey.set(v.hotKey)
    }

    private func updateIslands(_ v: SettingsValues) {
        let screens = NSScreen.screens
        // On one display only, the one with the notch if there is one.
        let single = (screens.first { $0.safeAreaInsets.top > 0 } ?? screens.first).map { [$0] } ?? []
        let wanted = !v.island ? [] : v.islandOnAllDisplays ? screens : single
        for (id, island) in islands where !wanted.contains(where: { $0.uuid == id && NotchGeometry($0) == island.notch }) {
            island.panel.orderOut(nil)
            islands[id] = nil
        }
        for screen in wanted {
            let id = screen.uuid, size = IslandView.window
            let panel = islands[id]?.panel ?? {
                let notch = NotchGeometry(screen)
                let panel = PlayerPanel(level: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3), coversFullScreen: notch.isReal)
                panel.host(IslandView(notch: notch, name: "island" + id).environment(model))
                panel.onEscape = { NotificationCenter.default.post(name: .closePlayers, object: nil) }
                islands[id] = (panel, notch)
                return panel
            }()
            let frame = CGRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            panel.orderFrontRegardless()
        }
    }

    private func updateDock(_ v: SettingsValues) {
        guard v.dockPlayer, let geometry = DockGeometry.current() else { dock?.panel.orderOut(nil); dock = nil; return }
        if dock?.geometry.edge != geometry.edge {
            dock?.panel.orderOut(nil)
            // Below the Dock itself, so its labels and menus stay on top.
            let panel = PlayerPanel(level: NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) - 1), coversFullScreen: false)
            panel.host(DockPlayerView(edge: geometry.edge).environment(model))
            panel.onEscape = { NotificationCenter.default.post(name: .closePlayers, object: nil) }
            dock = (panel, geometry)
        }
        dock?.geometry = geometry
        dock?.panel.setFrame(geometry.frame(DockPlayerView.window), display: true)
        dock?.panel.orderFrontRegardless()
    }

    private func updateFloating(_ v: SettingsValues) {
        guard v.floatingPlayer else {
            if let floating { remember(floating); floating.orderOut(nil); model.nowPlaying.setWatched(false, by: "floating") }
            floating = nil
            return
        }
        if let floating { keepOnScreen(floating); return }
        let panel = PlayerPanel(level: .floating)
        panel.host(FloatingPlayerView().environment(model))
        let size = FloatingPlayerView.window, area = NSScreen.main?.visibleFrame ?? .zero
        var top = CGPoint(x: area.maxX - size.width, y: area.maxY - 8)
        if let saved = UserDefaults.standard.array(forKey: Self.originKey) as? [Double], saved.count == 2 { top = CGPoint(x: saved[0], y: saved[1]) }
        panel.setFrame(CGRect(x: top.x, y: top.y - size.height, width: size.width, height: size.height), display: true)
        floating = panel
        keepOnScreen(panel)
        panel.orderFrontRegardless()
        model.nowPlaying.setWatched(true, by: "floating")
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self, weak panel] _ in
            MainActor.assumeIsolated { if let panel { self?.remember(panel) } }
        }
    }

    private func remember(_ panel: NSPanel) { UserDefaults.standard.set([panel.frame.minX, panel.frame.maxY], forKey: Self.originKey) }

    /// A display may have gone since last time.
    private func keepOnScreen(_ panel: NSPanel) {
        let handle = CGRect(x: panel.frame.midX - 60, y: panel.frame.maxY - 120, width: 120, height: 80)
        guard !NSScreen.screens.contains(where: { $0.visibleFrame.intersects(handle) }), let area = NSScreen.main?.visibleFrame else { return }
        panel.setFrameTopLeftPoint(CGPoint(x: area.maxX - panel.frame.width, y: area.maxY - 8))
    }

    func toggleMenu() { menuBar?.toggle() }

    /// Opens the floating player ready to type, from anywhere.
    func search() {
        if let floating, floating.isKeyWindow { model.preferences.values.floatingPlayer = false; return }
        model.preferences.values.floatingPlayer = true
        floating?.makeKeyAndOrderFront(nil)
        // The view has to exist before it can listen.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            NotificationCenter.default.post(name: .searchMusic, object: nil)
        }
    }
}

/// One shortcut that works in every app. Needs no permission, because it only hears its own keys.
@MainActor
final class HotKey {
    var action: (() -> Void)?
    private var reference: EventHotKeyRef?
    private var current = HotKeyChoice.off
    private var isInstalled = false

    func set(_ choice: HotKeyChoice) {
        guard choice != current else { return }
        current = choice
        if let reference { UnregisterEventHotKey(reference) }
        reference = nil
        let keys: (Int, Int)? = switch choice {
        case .off: nil
        case .controlOptionM: (kVK_ANSI_M, controlKey | optionKey)
        case .controlOptionSpace: (kVK_Space, controlKey | optionKey)
        case .optionCommandM: (kVK_ANSI_M, cmdKey | optionKey)
        }
        guard let keys else { return }
        install()
        RegisterEventHotKey(UInt32(keys.0), UInt32(keys.1), EventHotKeyID(signature: 0x4F565254, id: 1), GetApplicationEventTarget(), 0, &reference)
    }

    private func install() {
        guard !isInstalled else { return }
        isInstalled = true
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            let key = Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { key.action?() }
            return noErr
        }, 1, &type, Unmanaged.passUnretained(self).toOpaque(), nil)
    }
}
