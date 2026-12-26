import AppKit
import SwiftUI

/// The song in the menu bar. Click it for the player and the wallpaper shortcuts.
@MainActor
final class MenuBarController {
    private let model: AppModel
    private let item = NSStatusBar.system.statusItem(withLength: 28)
    private let panel = PlayerPanel(level: .popUpMenu)
    private var isOpen = false

    init(model: AppModel) {
        self.model = model
        guard let button = item.button else { return }
        let host = NSHostingView(rootView: MenuBarItem { [weak self] in self?.toggle() } onWidth: { [weak self] width in
            // Not right away: this is heard in the middle of layout, and the item lays itself out again.
            Task { @MainActor in self?.item.length = width }
        }.environment(model))
        host.sizingOptions = []
        host.frame = button.bounds
        host.autoresizingMask = [.width, .height]
        button.addSubview(host)
        button.setAccessibilityLabel("Overture")
        panel.host(MenuPanel().environment(model))
        panel.onEscape = { [weak self] in self?.close() }
    }

    func toggle() { isOpen ? close() : open() }

    private func open() {
        guard let anchor = item.button?.window?.frame, let screen = item.button?.window?.screen ?? NSScreen.main else { return }
        let size = MenuPanel.window
        let x = min(max(anchor.midX - size.width / 2, screen.frame.minX), screen.frame.maxX - size.width)
        panel.setFrame(CGRect(x: x, y: anchor.minY - size.height, width: size.width, height: size.height), display: true)
        panel.orderFrontRegardless()
        isOpen = true
        model.nowPlaying.setWatched(true, by: "menu")
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        panel.orderOut(nil)
        model.nowPlaying.setWatched(false, by: "menu")
    }

    /// Whether a click there belongs to us rather than to the rest of the Mac.
    func contains(_ point: CGPoint) -> Bool { item.button?.window?.frame.contains(point) ?? false }
}

private struct MenuBarItem: View {
    let toggle: () -> Void
    let onWidth: (CGFloat) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let playing = model.nowPlaying
        HStack(spacing: 6) {
            if model.preferences.values.menuBarPlayer, let track = playing.track {
                HStack(spacing: 6) {
                    Cover(image: playing.artwork, side: 17, radius: 4.5)
                    Text(track.title).font(.system(size: 13, weight: .medium)).lineLimit(1).frame(maxWidth: 130).fixedSize()
                }
                .contentShape(.rect).onTapGesture(perform: toggle)
                Button { playing.playPause() } label: { Image(systemName: playing.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 12)).frame(width: 16, height: 20).contentShape(.rect) }
                    .buttonStyle(PressStyle()).accessibilityLabel(playing.isPlaying ? "Pause" : "Play")
            } else {
                Image(systemName: "circle.lefthalf.filled.inverse").font(.system(size: 14)).frame(width: 18, height: 20).contentShape(.rect).onTapGesture(perform: toggle)
            }
        }
        .padding(.horizontal, 6)
        .fixedSize()
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { onWidth($0) }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
