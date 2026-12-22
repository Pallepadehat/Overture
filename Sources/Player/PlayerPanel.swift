import AppKit
import SwiftUI

/// A window with no window about it: clear, above others, and never taking focus from the app
/// in use unless there is something to type.
final class PlayerPanel: NSPanel {
    var onEscape: (() -> Void)?

    init(level: NSWindow.Level, coversFullScreen: Bool = true) {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = true
        self.level = level
        collectionBehavior = [.canJoinAllSpaces, .stationary, coversFullScreen ? .fullScreenAuxiliary : .fullScreenNone, .ignoresCycle]
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
    }

    override var canBecomeKey: Bool { true }

    // Glass goes flat and grey in a window that isn't focused, and these almost never are. AppKit
    // asks these privately; if it ever stops, the glass is only a little duller.
    @objc(_hasActiveAppearance) private var hasActiveLook: Bool { true }
    @objc(_hasKeyAppearance) private var hasKeyLook: Bool { true }
    @objc(_hasActiveControls) private var hasActiveControlsLook: Bool { true }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
    /// Panels hang past the screen's edge on purpose; the clear part doesn't matter.
    override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { frame }

    func host(_ view: some View) {
        let host = PanelHost(rootView: AnyView(view.environment(\.colorScheme, .dark)))
        host.sizingOptions = []
        contentView = host
        // Otherwise the search field takes the keyboard as soon as the panel appears.
        initialFirstResponder = host
    }
}

private final class PanelHost: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Takes the keyboard while there is something to type, and hands it back to the app in use after.
struct KeyboardClaim: NSViewRepresentable {
    let isWanted: Bool
    func makeNSView(context: Context) -> Claim { Claim() }
    func updateNSView(_ view: Claim, context: Context) { view.isWanted = isWanted }

    final class Claim: NSView {
        var isWanted = false {
            didSet {
                guard isWanted != oldValue else { return }
                if isWanted { window?.makeKey() } else { Self.release(window) }
            }
        }
        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil, isWanted { Self.release(window) }
            super.viewWillMove(toWindow: newWindow)
        }
        /// A panel only stops being key by leaving the screen, so it does, for an instant.
        private static func release(_ window: NSWindow?) {
            Task { @MainActor in
                guard let window, window.isKeyWindow, window.isVisible, !(window.firstResponder is NSText) else { return }
                window.orderOut(nil)
                window.orderFrontRegardless()
            }
        }
    }
}

/// Hover that works while another app is in front.
struct HoverArea: NSViewRepresentable {
    let action: (Bool) -> Void
    func makeNSView(context: Context) -> Area { let view = Area(); view.action = action; return view }
    func updateNSView(_ view: Area, context: Context) { view.action = action }

    final class Area: NSView {
        var action: ((Bool) -> Void)?
        private var isInside = false
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
            // Resizing under a still pointer sends no event, so look.
            if let window { set(bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))) }
        }
        override func mouseEntered(with event: NSEvent) { set(true) }
        override func mouseExited(with event: NSEvent) { set(false) }
        private func set(_ inside: Bool) {
            guard inside != isInside else { return }
            isInside = inside
            Task { @MainActor in self.action?(self.isInside) }
        }
    }
}
