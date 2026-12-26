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
    private static let placeKey = "floatingPlayerPlace"
    private var floatingWidth = 0.0
    /// Told by the player itself, which is as tall as what it shows.
    var floatingHeight: CGFloat = 170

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
        if let floating {
            floating.level = v.floatingOnTop ? .floating : .normal
            // A larger size or another style may need more room than there is beside it.
            if v.floatingWidth != floatingWidth {
                let old = floatingWidth
                floatingWidth = v.floatingWidth
                keepOnScreen(floating)
                fitFloating(max(old, floatingWidth))
                Task { [weak self] in try? await Task.sleep(for: .milliseconds(700)); if let self { fitFloating(floatingWidth) } }
            }
            return
        }
        let panel = PlayerPanel(level: v.floatingOnTop ? .floating : .normal)
        panel.host(FloatingPlayerView().environment(model))
        floatingWidth = v.floatingWidth
        panel.setContentSize(CGSize(width: floatingWidth + FloatingPlayerView.inset * 2, height: FloatingPlayerView.height))
        let area = NSScreen.main?.visibleFrame ?? .zero, defaults = UserDefaults.standard
        if let saved = defaults.array(forKey: Self.placeKey) as? [Double], saved.count == 2 {
            place(panel, at: CGPoint(x: saved[0], y: saved[1]))
        } else if let old = defaults.array(forKey: "floatingPlayerTopLeft") as? [Double], old.count == 2 {
            // It used to sit in the middle of a window 400 wide.
            place(panel, at: CGPoint(x: old[0] + (400 - v.floatingWidth) / 2, y: old[1] - FloatingPlayerView.inset))
        } else {
            place(panel, at: CGPoint(x: area.maxX - v.floatingWidth - 26, y: area.maxY - 34))
        }
        floating = panel
        keepOnScreen(panel)
        panel.orderFrontRegardless()
        model.nowPlaying.setWatched(true, by: "floating")
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self, weak panel] _ in
            MainActor.assumeIsolated { if let panel { self?.remember(panel) } }
        }
    }

    /// The player's own top left corner, inside its larger window.
    private func place(of panel: NSPanel) -> CGPoint { CGPoint(x: panel.frame.minX + FloatingPlayerView.inset, y: panel.frame.maxY - FloatingPlayerView.inset) }
    private func place(_ panel: NSPanel, at point: CGPoint) { panel.setFrameTopLeftPoint(CGPoint(x: point.x - FloatingPlayerView.inset, y: point.y + FloatingPlayerView.inset)) }

    /// The window is no wider than it must be: macOS shows it only on the display most of it is on.
    func fitFloating(_ width: Double) {
        guard let floating else { return }
        var frame = floating.frame
        frame.size.width = width + FloatingPlayerView.inset * 2
        if frame != floating.frame { floating.setFrame(frame, display: true) }
    }

    private func remember(_ panel: NSPanel) {
        guard !model.preferences.isTemporary else { return }
        let point = place(of: panel)
        UserDefaults.standard.set([point.x, point.y], forKey: Self.placeKey)
    }

    /// A display may have gone since last time, or the player grown.
    private func keepOnScreen(_ panel: NSPanel) {
        guard let area = screen(under: panel)?.visibleFrame else { return }
        let point = place(of: panel), better = FloatingPlace.clamped(point, width: floatingWidth, in: area)
        if better != point { place(panel, at: better) }
    }

    private func screen(under panel: NSPanel) -> NSScreen? {
        let point = place(of: panel), handle = CGRect(x: point.x, y: point.y - 120, width: floatingWidth, height: 120)
        let screen = NSScreen.screens.max { Self.overlap($0, handle) < Self.overlap($1, handle) }
        return screen.map { Self.overlap($0, handle) > 0 ? $0 : NSScreen.main ?? $0 }
    }
    private static func overlap(_ screen: NSScreen, _ rect: CGRect) -> CGFloat { let r = screen.frame.intersection(rect); return r.isNull ? 0 : r.width * r.height }

    func moveFloating(to corner: FloatingPlace.Corner) {
        guard let floating, let area = screen(under: floating)?.visibleFrame else { return }
        let gap: CGFloat = 14, height = floatingHeight
        place(floating, at: CGPoint(x: corner.isRight ? area.maxX - floatingWidth - gap : area.minX + gap, y: corner.isBottom ? area.minY + height + gap : area.maxY - gap))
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
