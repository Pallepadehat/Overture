import AppKit
import SwiftUI

/// Overture's ordinary windows. While one is open the app is in the Dock and can take focus.
@MainActor
enum AppWindows {
    private static var open: Set<ObjectIdentifier> = []

    static func present(_ window: NSWindow) {
        open.insert(ObjectIdentifier(window))
        NSApp.setActivationPolicy(.regular)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    static func closing(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        open.remove(ObjectIdentifier(window))
        if open.isEmpty { NSApp.setActivationPolicy(.accessory) }
    }
}

enum LibraryFilter: Hashable {
    case all, favorites, yours, collection(SceneCollection)

    static let bar: [LibraryFilter] = [.all, .favorites, .yours] + SceneCollection.allCases.map(LibraryFilter.collection)

    init?(name: String) {
        guard let match = Self.bar.first(where: { $0.title.lowercased().hasPrefix(name.lowercased()) }) else { return nil }
        self = match
    }

    var title: String {
        switch self {
        case .all: "All"
        case .favorites: "Favorites"
        case .yours: "Yours"
        case .collection(let c): c.title
        }
    }

    var detail: String {
        switch self {
        case .all: ""
        case .favorites: "The ones you gave a heart"
        case .yours: "Your own photos and videos"
        case .collection(let c): c.detail
        }
    }
}

@MainActor @Observable
final class LibraryNavigation {
    var filter = LibraryFilter.all { didSet { if filter != oldValue { search = "" } } }
    var search = ""
    /// Nothing moves in a library nobody is looking at.
    var isInFront = false
    /// The display being chosen for, while each has its own.
    var display: String?
}

@MainActor
final class LibraryWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let navigation = LibraryNavigation()
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show(_ filter: LibraryFilter? = nil) {
        if let filter { navigation.filter = filter }
        let isNew = window == nil, window = window ?? make()
        self.window = window
        AppWindows.present(window)
        // Search waits to be asked for, rather than blinking at whoever came to look.
        if isNew { Task { window.makeFirstResponder(nil) } }
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1120, height: 780),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Wallpaper Library"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isReleasedWhenClosed = false
        window.backgroundColor = NSColor(red: 0.045, green: 0.047, blue: 0.055, alpha: 1)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentMinSize = CGSize(width: 940, height: 560)
        // An empty toolbar gives the window's buttons room beside the filters.
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Library")
        let host = NSHostingView(rootView: LibraryView().environment(model).environment(navigation).environment(\.colorScheme, .dark))
        host.sizingOptions = []
        window.contentView = host
        return window
    }

    func windowDidBecomeKey(_ notification: Notification) { navigation.isInFront = true }
    func windowDidResignKey(_ notification: Notification) { navigation.isInFront = false }

    /// Gives everything back: the library is opened now and then, but Overture runs all day.
    func windowWillClose(_ notification: Notification) {
        AppWindows.closing(notification)
        navigation.isInFront = false
        window?.delegate = nil
        window?.contentView = nil
        window = nil
        model.library.releaseThumbnails()
    }
}

/// A wallpaper, moving, as part of a window.
struct LivePreview: NSViewRepresentable {
    let wallpaper: Wallpaper
    var isMoving: Bool
    /// Follows the pointer, as on the desktop.
    var isSpatial = false

    func makeNSView(context: Context) -> BackdropView {
        let view = PreviewView(frame: .zero)
        view.isPreview = true
        view.isSuspended = true
        view.fade = 0.6
        return view
    }

    func updateNSView(_ view: BackdropView, context: Context) {
        view.isActive = isMoving
        view.isSpatial = isSpatial
        view.isSuspended = !(isMoving && isSpatial)
        view.show(wallpaper.backdrop)
    }

    static func dismantleNSView(_ view: BackdropView, coordinator: ()) { view.clear() }

    private final class PreviewView: BackdropView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}
