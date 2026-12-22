import AppKit
import Observation
import SwiftUI

@MainActor @Observable
final class LockModel {
    var isPreview = false
    /// The login controls are being used, so the art makes room for them.
    var isLoginOpen = false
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
    private var openUntil = Date.distantPast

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
            MainActor.assumeIsolated { if self?.isShowing == true { self?.arrange() } }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, asleep) in [(NSWorkspace.screensDidSleepNotification, true), (NSWorkspace.screensDidWakeNotification, false)] {
            workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.displaysAsleep = asleep; self?.update() }
            }
        }
        PowerState.shared.observe { [weak self] in self?.update() }
        if (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool == true { locked() }
    }

    private func locked() {
        model.desktop.isLocked = true
        guard model.preferences.values.lockEnabled, LockSpace.shared != nil else { return }
        if isShowing { dismiss(animated: false) }
        present(preview: false)
    }

    private func unlocked() {
        model.desktop.isLocked = false
        if isShowing, !state.isPreview { dismiss() }
    }

    func togglePreview() {
        if isShowing { if state.isPreview { dismiss() } } else { present(preview: true) }
    }

    private func present(preview: Bool) {
        isShowing = true
        state.isPreview = preview
        state.isLoginOpen = false
        if preview, model.nowPlaying.track == nil { model.nowPlaying.startDemo() }
        model.nowPlaying.isWatched = true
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
        model.nowPlaying.isWatched = false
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
                window.panel.setFrame(screen.frame, display: true)
            } else {
                let window = LockWindow(screen: screen, model: model, state: state) { [weak self] in self?.dismiss() }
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
        var overControls = false
        for (id, window) in windows {
            let frame = window.panel.frame
            let point = CGPoint(x: mouse.x - frame.minX, y: frame.maxY - mouse.y)
            let hit = frame.contains(mouse) && (state.regions[id]?.values.contains { $0.contains(point) } ?? false)
            overControls = overControls || hit
            window.panel.ignoresMouseEvents = !hit && !state.isPreview
        }
        guard !state.isPreview else { return }

        // These counters keep running while the password field blocks everything else. They
        // say when a key was last pressed, never which one.
        let sinceKey = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        let sinceMove = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .mouseMoved)
        let sinceClick = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .leftMouseDown)
        let nearLogin = windows.values.contains { w in
            let f = w.panel.frame
            return f.contains(mouse) && mouse.y < f.minY + f.height * LockLayout.loginArea && abs(mouse.x - f.midX) < f.width * 0.25
        }
        if sinceKey < 0.4 || (nearLogin && min(sinceMove, sinceClick) < 0.4) || (!overControls && sinceClick < 0.4) {
            openUntil = Date(timeIntervalSinceNow: 8)
        }
        let open = openUntil > .now
        if open != state.isLoginOpen {
            state.isLoginOpen = open
            windows.values.forEach { $0.setLoginOpen(open) }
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

/// Back to front: wallpaper, clock, the photo's subject, controls.
@MainActor
final class LockWindow {
    let panel: NSPanel
    let backdrop = BackdropView(frame: .zero)
    private let root = NSView()
    private let holder = NSView()
    private let clock: NSView
    private let controls: NSView
    private let model: AppModel
    private var subject: SubjectView?
    private var subjectURL: URL?
    private let pixels: CGSize

    init(screen: NSScreen, model: AppModel, state: LockModel, onCancel: @escaping () -> Void) {
        let window = LockPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.allowsKey = state.isPreview
        window.onCancel = onCancel
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.ignoresMouseEvents = !state.isPreview
        window.level = NSWindow.Level(rawValue: Int(Int32.max - 2))
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.canBecomeVisibleWithoutLogin = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.alphaValue = 0
        panel = window
        pixels = screen.pixelSize
        self.model = model

        let id = screen.uuid
        clock = ClickThroughHost(rootView: LockClockLayer().environment(model).environment(state))
        controls = ClickThroughHost(rootView: LockControlsLayer(screenID: id, close: onCancel).environment(model).environment(state))
        root.wantsLayer = true
        holder.wantsLayer = true
        window.contentView = root
        for view in [holder, clock, controls] {
            view.frame = root.bounds
            view.autoresizingMask = [.width, .height]
            root.addSubview(view)
        }
        backdrop.frame = holder.bounds
        holder.addSubview(backdrop)
        backdrop.onParallax = { [weak self] in self?.subject?.setParallax($0) }
    }

    func open() {
        LockSpace.shared?.adopt(panel)
        panel.orderFrontRegardless()
        if panel.canBecomeKey { NSApp.activate(); panel.makeKey() }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.5; panel.animator().alphaValue = 1 }
    }

    func close(animated: Bool) {
        let panel = panel, backdrop = backdrop
        guard animated else { backdrop.clear(); panel.orderOut(nil); return }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.35; panel.animator().alphaValue = 0 } completionHandler: {
            MainActor.assumeIsolated { backdrop.clear(); panel.orderOut(nil) }
        }
    }

    func show(_ next: Backdrop, clock: PlaybackClock, subjectInFront: Bool) {
        backdrop.show(next, clock: clock, separateSubject: subjectInFront)
        var url: URL?
        if subjectInFront, case .spatial(_, let file) = next { url = file }
        guard url != subjectURL else { return }
        subjectURL = url
        subject?.removeFromSuperview()
        subject = nil
        if let url {
            let area = LockLayout.clockArea(root.bounds.size, model.preferences.values)
            let view = SubjectView(url: url, size: pixels, clock: area) { [weak self] hidden in
                guard let self, let view = self.subject, self.subjectURL == url else { return }
                // Stepping in front is only nice while the time can still be read.
                if hidden < 0.3 { self.root.addSubview(view, positioned: .above, relativeTo: self.clock) }
            }
            view.frame = root.bounds
            root.addSubview(view, positioned: .below, relativeTo: self.clock)
            subject = view
        }
    }

    /// Opens a soft-edged gap over the system's login controls, which sit underneath.
    func setLoginOpen(_ open: Bool) {
        guard let layer = holder.layer else { return }
        let closed: [NSNumber] = [0, 0.001, 0.002], opened: [NSNumber] = [0, 0.62, 1]
        let mask = layer.mask as? CAGradientLayer ?? {
            let mask = CAGradientLayer()
            mask.type = .radial
            mask.colors = [CGColor.clear, CGColor.clear, CGColor.black]
            mask.locations = closed
            mask.startPoint = CGPoint(x: 0.5, y: LockLayout.loginArea * 0.42)
            let radius = min(420, holder.bounds.width * 0.32)
            mask.endPoint = CGPoint(x: 0.5 + radius / max(1, holder.bounds.width), y: LockLayout.loginArea * 1.42)
            mask.frame = layer.bounds
            layer.mask = mask
            return mask
        }()
        let animation = CABasicAnimation(keyPath: "locations")
        animation.fromValue = mask.presentation()?.locations ?? mask.locations
        animation.toValue = open ? opened : closed
        animation.duration = 0.45
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            // A mask costs an extra pass per frame; drop it once it hides nothing.
            if !open, mask.locations == closed { layer.mask = nil }
        }
        mask.locations = open ? opened : closed
        mask.add(animation, forKey: "locations")
        CATransaction.commit()
    }
}
