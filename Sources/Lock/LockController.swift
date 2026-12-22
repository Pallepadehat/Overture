import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class LockModel {
    var isPreview = false
    /// Where each window has something to click, measured from its top-left corner.
    @ObservationIgnored var regions: [String: [String: CGRect]] = [:]
}

/// Covers the lock screen on every display while the Mac is locked, or while previewing.
@MainActor
final class LockController {
    private let model: AppModel
    let state = LockModel()
    private var windows: [String: LockWindow] = [:]
    private(set) var isShowing = false
    private var watcher: Timer?
    private var displaysAsleep = false
    private let wallpaper = LockWallpaper()

    init(model: AppModel) { self.model = model }

    func start() {
        let center = DistributedNotificationCenter.default()
        center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.locked() }
        }
        center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.unlocked() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateWallpaper(); if self?.isShowing == true { self?.arrange() } }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displaysAsleep = asleep; self?.update() }
            }
        }
        PowerState.shared.observe { [weak self] in self?.update() }
        updateWallpaper()
        if (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true { locked() }
    }

    /// Keeps macOS's own wallpaper and clock in step with the settings, ready for the next lock.
    func updateWallpaper() {
        guard !model.preferences.isTemporary || CommandLine.arguments.contains("--wallpaper") else { return }
        let values = model.preferences.values, isOn = values.lockEnabled && LockSpace.shared != nil
        wallpaper.update(isOn: isOn) { [model] in model.library.wallpaper(model.wallpaperID(for: $0)) }
        SystemClock.setHidden(isOn && values.clock)
    }

    func stop() {
        wallpaper.stop()
        SystemClock.setHidden(false)
    }

    private func locked() {
        model.desktop.isLocked = true
        guard model.preferences.values.lockEnabled, LockSpace.shared != nil else { return }
        if isShowing { dismiss(animated: false) }
        wallpaper.check()
        present(preview: false)
    }

    private func unlocked() {
        model.desktop.isLocked = false
        if isShowing, !state.isPreview { dismiss() }
    }

    func togglePreview() {
        if isShowing { if state.isPreview { dismiss() } } else { present(preview: true) }
    }

    #if DEBUG
    /// The real thing, over an unlocked desktop.
    func presentAsLocked() { wallpaper.check(); present(preview: false) }
    #endif

    private func present(preview: Bool) {
        isShowing = true
        state.isPreview = preview
        if preview, model.nowPlaying.track == nil { model.nowPlaying.startDemo() }
        model.nowPlaying.setWatched(true, by: "lock")
        model.status.isWatched = true
        arrange()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.watchInput() } }
        timer.tolerance = 0.03
        RunLoop.main.add(timer, forMode: .common)
        watcher = timer
    }

    func dismiss(animated: Bool = true) {
        isShowing = false
        watcher?.invalidate()
        watcher = nil
        model.nowPlaying.setWatched(false, by: "lock")
        model.nowPlaying.wantsMotion = model.wantsDesktopMotion
        model.nowPlaying.stopDemo()
        model.status.isWatched = false
        windows.values.forEach { $0.close(animated: animated) }
        windows.removeAll()
        state.regions.removeAll()
    }

    private func arrange() {
        let connected = NSScreen.screens
        for (id, window) in windows where !connected.contains(where: { $0.uuid == id }) {
            window.close(animated: false)
            windows[id] = nil
        }
        for screen in connected {
            if let window = windows[screen.uuid] {
                window.setFrame(screen.frame)
            } else {
                let window = LockWindow(screen: screen, model: model, state: state, wallpaper: state.isPreview ? nil : wallpaper.view(for: screen.uuid)) { [weak self] in self?.dismiss() }
                windows[screen.uuid] = window
                configure(window, id: screen.uuid)
                window.open()
            }
        }
        update()
    }

    private func configure(_ window: LockWindow, id: String) {
        window.show(model.lockBackdrop(for: id), clock: model.nowPlaying.clock,
                    subjectInFront: model.preferences.values.subjectInFront && model.preferences.values.clock)
    }

    /// Called whenever the song, its media or a setting changes.
    func update() {
        guard isShowing else { return }
        model.nowPlaying.wantsMotion = model.preferences.values.lockExpanded || model.wantsDesktopMotion
        let values = model.preferences.values
        for (id, window) in windows {
            window.backdrop.smooth = values.smoothMotion
            window.backdrop.isSpatial = values.spatial
            configure(window, id: id)
            window.backdrop.isActive = !displaysAsleep && (state.isPreview || PowerState.shared.allows(values.motion))
            window.backdrop.isSuspended = displaysAsleep
            window.backdrop.follow(model.nowPlaying.clock)
        }
    }

    /// Clicks and keys belong to the login window below; only our own controls take the pointer.
    private func watchInput() {
        guard !displaysAsleep else { return }
        let mouse = NSEvent.mouseLocation
        for (id, window) in windows {
            let frame = window.panel.frame
            let point = CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
            let hit = frame.contains(mouse) && (state.regions[id]?.values.contains { $0.contains(point) } ?? false)
            window.panel.ignoresMouseEvents = !hit && !state.isPreview
        }
    }
}

private final class LockPanel: NSPanel {
    var onCancel: (() -> Void)?
    var allowsKey = false
    override var canBecomeKey: Bool { allowsKey }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class ClickThroughHost<Content: View>: NSHostingView<Content> {
    /// The app is never active on the lock screen, so the first click has to count.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The clock, the photo's subject and the player. Only a preview also holds the picture; on the
/// real lock screen that is drawn in macOS's wallpaper, beneath its login controls.
@MainActor
final class LockWindow {
    let panel: NSPanel
    let backdrop: BackdropView
    private let isPreview: Bool
    private let root = NSView()
    private let clock: NSView
    private let model: AppModel
    private var subject: SubjectView?
    private var subjectHolder: NSView?
    private var subjectURL: URL?
    private let pixels: CGSize

    init(screen: NSScreen, model: AppModel, state: LockModel, wallpaper: BackdropView?, onCancel: @escaping () -> Void) {
        let window = LockPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.level = NSWindow.Level(rawValue: Int(Int32.max - 2))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.canBecomeVisibleWithoutLogin = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.alphaValue = 0
        window.allowsKey = state.isPreview
        window.onCancel = onCancel
        window.ignoresMouseEvents = !state.isPreview
        panel = window
        isPreview = state.isPreview
        backdrop = wallpaper ?? BackdropView(frame: .zero)
        pixels = screen.pixelSize
        self.model = model

        let id = screen.uuid
        clock = ClickThroughHost(rootView: LockClockLayer().environment(model).environment(state))
        let controls = ClickThroughHost(rootView: LockControlsLayer(screenID: id, close: onCancel).environment(model).environment(state))
        root.wantsLayer = true
        window.contentView = root
        for view in (isPreview ? [backdrop] : []) + [clock, controls] {
            view.frame = root.bounds
            view.autoresizingMask = [.width, .height]
            root.addSubview(view)
        }
        backdrop.onParallax = { [weak self] offset in self?.subject?.setParallax(offset) }
    }

    func setFrame(_ frame: CGRect) { panel.setFrame(frame, display: true) }

    func open() {
        LockSpace.shared?.adopt(panel)
        panel.orderFrontRegardless()
        if panel.canBecomeKey { NSApp.activate(); panel.makeKey() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.5; panel.animator().alphaValue = 1 }
    }

    func close(animated: Bool) {
        let panel = panel, backdrop = backdrop
        backdrop.isActive = false
        guard animated else { backdrop.clear(); panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.35; panel.animator().alphaValue = 0 } completionHandler: {
            MainActor.assumeIsolated { backdrop.clear(); panel.orderOut(nil) }
        }
    }

    func show(_ next: Backdrop, clock: PlaybackClock, subjectInFront: Bool) {
        backdrop.show(next, clock: clock)
        var url: URL?
        if subjectInFront, case .spatial(_, let file) = next { url = file }
        guard url != subjectURL else { return }
        subjectURL = url
        subjectHolder?.removeFromSuperview()
        subjectHolder = nil
        subject = nil
        guard let url else { return }
        // A second copy of what the wallpaper already shows, so where it ends can't be seen.
        let holder = AboveLoginView(frame: root.bounds)
        holder.isHidden = true
        holder.autoresizingMask = [.width, .height]
        let view = SubjectView(url: url, size: pixels, clock: LockLayout.clockArea(root.bounds.size, model.preferences.values)) { [weak holder] hidden in
            // Stepping in front of the clock is only nice while the time can still be read.
            holder?.isHidden = hidden >= 0.3
        }
        view.frame = holder.bounds
        view.autoresizingMask = [.width, .height]
        holder.addSubview(view)
        root.addSubview(holder, positioned: .above, relativeTo: self.clock)
        subject = view
        subjectHolder = holder
    }
}

/// Lets go above the bottom of the screen, where macOS keeps the password field and the list of
/// people. Only for a copy of something the wallpaper shows in full.
private final class AboveLoginView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let mask = CAGradientLayer(), base = LockLayout.loginArea
        mask.colors = [0, 0, 0.25, 0.75, 1].map { CGColor(gray: 0, alpha: $0) }
        mask.locations = [0, base - 0.01, base + 0.04, base + 0.1, base + 0.15].map { NSNumber(value: Double($0)) }
        mask.startPoint = CGPoint(x: 0.5, y: 0)
        mask.endPoint = CGPoint(x: 0.5, y: 1)
        layer?.mask = mask
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.mask?.frame = bounds
        CATransaction.commit()
    }
}
