import AppKit
import IOKit.ps

/// Whether the Mac is on power, and whether the user asked it to save energy.
@MainActor
final class PowerState {
    static let shared = PowerState()
    private(set) var onBattery = PowerState.readOnBattery()
    var lowPower: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }
    private var observers: [() -> Void] = []

    private init() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        if let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let state = Unmanaged<PowerState>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { state.changed() }
        }, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.changed() }
        }
    }

    func observe(_ action: @escaping () -> Void) { observers.append(action) }
    private func changed() { onBattery = Self.readOnBattery(); observers.forEach { $0() } }

    private static func readOnBattery() -> Bool {
        let info = IOPSCopyPowerSourcesInfo().takeRetainedValue()
        return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? == kIOPMBatteryPowerKey
    }

    func allows(_ policy: MotionPolicy) -> Bool {
        switch policy {
        case .always: !lowPower
        case .onPower: !onBattery && !lowPower
        case .never: false
        }
    }
}

/// One window per display, just above the system wallpaper and below the desktop icons.
@MainActor
final class DesktopController {
    @MainActor private final class Screen {
        let window: NSWindow
        let view = BackdropView(frame: .zero)
        init(_ screen: NSScreen) {
            window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            window.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            window.ignoresMouseEvents = true
            window.isReleasedWhenClosed = false
            window.hasShadow = false
            window.backgroundColor = .black
            window.isExcludedFromWindowsMenu = true
            window.animationBehavior = .none
            window.contentView = view
        }
    }

    private let model: AppModel
    private var screens: [String: Screen] = [:]
    /// The real lock screen covers everything, so the desktop stops drawing behind it.
    var isLocked = false { didSet { updateActivity() } }
    private var displaysAsleep = false { didSet { updateActivity() } }
    private let focus = DesktopFocus()

    init(model: AppModel) { self.model = model }

    func start() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.update() }
        }
        center.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateActivity() }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysAsleep = true }
        }
        workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.displaysAsleep = false }
        }
        PowerState.shared.observe { [weak self] in self?.updateActivity() }
        focus.onChange = { [weak self] in self?.updateActivity() }
        focus.start()
        update()
    }

    /// Matches windows to the displays that are connected and what each should show.
    func update() {
        let connected = model.preferences.values.desktopEnabled ? NSScreen.screens : []
        let ids = Set(connected.map(\.uuid))
        for (id, screen) in screens where !ids.contains(id) {
            screen.view.clear()
            screen.window.orderOut(nil)
            screens[id] = nil
        }
        for display in connected {
            let screen = screens[display.uuid] ?? Screen(display)
            if screen.window.frame != display.frame { screen.window.setFrame(display.frame, display: true) }
            screen.view.frame = CGRect(origin: .zero, size: display.frame.size)
            screen.view.smooth = model.preferences.values.smoothMotion
            screen.view.isSpatial = model.preferences.values.spatial
            screen.view.show(model.desktopBackdrop(for: display.uuid), clock: model.nowPlaying.clock)
            if screens[display.uuid] == nil {
                screens[display.uuid] = screen
                screen.window.orderFront(nil)
            }
        }
        Parallax.shared.strength = Float(model.preferences.values.spatialStrength)
        updateActivity()
    }

    func follow(_ clock: PlaybackClock) { screens.values.forEach { $0.view.follow(clock) } }

    /// The wallpaper only moves while someone is looking at it, never behind an app being used.
    private func updateActivity() {
        focus.isPaused = isLocked || displaysAsleep
        let allowed = PowerState.shared.allows(model.preferences.values.motion) && !isLocked && !displaysAsleep
        for (id, screen) in screens {
            let isIdle = NSScreen.screens.first { $0.uuid == id }.map { focus.idle.contains($0.displayID) } ?? false
            let visible = isIdle && screen.window.occlusionState.contains(.visible) && !isLocked && !displaysAsleep
            screen.view.isActive = allowed && visible
            screen.view.isSuspended = !visible
        }
    }
}
