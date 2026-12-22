import SwiftUI

/// Which edge the Dock is on, and where its inner edge is.
struct DockGeometry: Equatable {
    enum Edge { case bottom, left, right }
    var edge: Edge
    /// The point on the Dock's inner edge, half way along the display.
    var anchor: CGPoint
    var screenID: String

    /// macOS keeps windows clear of the Dock, and that gap says where it is.
    static func edge(frame: CGRect, visible: CGRect) -> (Edge, CGFloat) {
        let left = visible.minX - frame.minX, right = frame.maxX - visible.maxX, bottom = visible.minY - frame.minY
        if left > 10, left > bottom { return (.left, left) }
        if right > 10, right > bottom { return (.right, right) }
        return (.bottom, bottom)
    }

    @MainActor static func current() -> DockGeometry? {
        let measured = NSScreen.screens.map { ($0, edge(frame: $0.frame, visible: $0.visibleFrame)) }
        // Only one display has the Dock. A hidden Dock leaves no gap anywhere, so use the main one.
        guard let (screen, (edge, inset)) = measured.max(by: { $0.1.1 < $1.1.1 }).flatMap({ $0.1.1 > 10 ? $0 : measured.first }) else { return nil }
        let f = screen.frame
        let point = switch edge {
        case .bottom: CGPoint(x: f.midX, y: f.minY + inset)
        case .left: CGPoint(x: f.minX + inset, y: f.midY)
        case .right: CGPoint(x: f.maxX - inset, y: f.midY)
        }
        return DockGeometry(edge: edge, anchor: point, screenID: screen.uuid)
    }

    func frame(_ size: CGSize) -> CGRect {
        switch edge {
        case .bottom: CGRect(x: anchor.x - size.width / 2, y: anchor.y - 1, width: size.width, height: size.height)
        case .left: CGRect(x: anchor.x - 1, y: anchor.y - size.height / 2, width: size.width, height: size.height)
        case .right: CGRect(x: anchor.x - size.width + 1, y: anchor.y - size.height / 2, width: size.width, height: size.height)
        }
    }
}

/// A tab that grows out of the Dock: same glass, no gap, square where the two meet.
struct DockPlayerView: View {
    static let window = CGSize(width: 440, height: 760)
    private enum Page { case queue, search, none }
    let edge: DockGeometry.Edge
    @Environment(AppModel.self) private var model
    @State private var isOpen = false
    @State private var isHovered = false
    @State private var page = Page.queue
    @State private var tab = PlayerTab.songs

    var body: some View {
        let playing = model.nowPlaying, shape = tabShape
        Group {
            if isOpen { player.transition(.blurReplace) }
            else if edge == .bottom { pill.transition(.blurReplace) }
            else { sidePill.transition(.blurReplace) }
        }
        .background { SoundGlow(scale: 0.55).frame(maxHeight: 130).frame(maxHeight: .infinity, alignment: .bottom) }
        .clipShape(shape)
        .background {
            // The glass runs on past the window's edge, so its rim never shows where the Dock begins.
            Color.clear.glassEffect(.clear.tint(.black.opacity(isOpen ? 0.42 : 0.24)), in: shape).padding(hiddenEdge, -28)
        }
        .contentShape(shape)
        .background(HoverArea { isHovered = $0 })
        .opacity(playing.track == nil ? 0 : 1)
        .allowsHitTesting(playing.track != nil)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: edge == .bottom ? .bottom : edge == .left ? .leading : .trailing)
        .ignoresSafeArea()
        .animation(.spring(duration: 0.42, bounce: 0.12), value: isOpen)
        .animation(.smooth(duration: 0.35), value: page)
        .animation(.smooth(duration: 0.3), value: model.search.results.count)
        .animation(.smooth(duration: 0.3), value: model.search.queue.count)
        .animation(.smooth(duration: 0.25), value: isHovered)
        .animation(.smooth, value: playing.track?.id)
        .onChange(of: isOpen) { _, open in playing.setWatched(open, by: "dock") }
        .onReceive(NotificationCenter.default.publisher(for: .closePlayers)) { _ in isOpen = false }
        #if DEBUG
        .onAppear {
            let a = CommandLine.arguments
            if a.contains("--dock") { isOpen = true }
            if a.contains("--dock-search") { page = .search; isOpen = true }
        }
        #endif
    }

    private var hiddenEdge: SwiftUI.Edge.Set { edge == .bottom ? .bottom : edge == .left ? .leading : .trailing }

    private var tabShape: UnevenRoundedRectangle {
        let r: CGFloat = isOpen ? 24 : 15
        return UnevenRoundedRectangle(topLeadingRadius: edge == .left ? 0 : r, bottomLeadingRadius: edge == .right ? r : 0,
                                      bottomTrailingRadius: edge == .left ? r : 0, topTrailingRadius: edge == .right ? 0 : r, style: .continuous)
    }

    private func open() { page = .queue; isOpen = true }

    // MARK: Open

    private var player: some View {
        let playing = model.nowPlaying
        return VStack(spacing: 0) {
            VStack(spacing: 0) {
                if page == .queue {
                    Text("Playing Next").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white.opacity(0.65))
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 17).padding(.top, 15).padding(.bottom, 3)
                    QueueList(height: 262)
                } else if page == .search {
                    SearchBar(tab: $tab, showsQueue: false).padding(.horizontal, 14).padding(.vertical, 14)
                    SearchResults(height: 262)
                }
            }
            .background(.black.opacity(0.16))
            if page != .none { Hairline() }
            VStack(spacing: 10) {
                HStack(spacing: 14) {
                    Button { isOpen = false } label: { Cover(image: playing.artwork, side: 60, radius: 13) }
                        .buttonStyle(PressStyle()).accessibilityLabel("Back to the small player")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playing.track?.title ?? "").font(.system(size: 15.5, weight: .semibold))
                        Text(playing.track?.artist ?? "").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.62))
                    }
                    .lineLimit(1)
                    Spacer(minLength: 6)
                    Waveform(isPlaying: playing.isPlaying).frame(width: 20, height: 18).opacity(0.85)
                }
                Scrubber()
                HStack {
                    pageButton(.queue, "list.bullet", "Playing next")
                    Spacer()
                    Transport()
                    Spacer()
                    pageButton(.search, "magnifyingglass", "Search")
                }
            }
            .padding(.horizontal, 17).padding(.top, 13).padding(.bottom, 9)
        }
        .foregroundStyle(.white)
        .frame(width: CompactPlayer.width)
    }

    private func pageButton(_ value: Page, _ symbol: String, _ label: String) -> some View {
        IconButton(symbol: symbol, size: 16, dim: page == value ? 1 : 0.7, label: label) { page = page == value ? .none : value }
    }

    // MARK: Small

    private var pill: some View {
        let playing = model.nowPlaying
        return HStack(spacing: 9) {
            Button(action: open) {
                HStack(spacing: 9) {
                    Cover(image: playing.artwork, side: 29, radius: 7)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(playing.track?.title ?? "").font(.system(size: 11.5, weight: .semibold))
                        Text(playing.track?.artist ?? "").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.65))
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).accessibilityLabel("Open the queue")
            if isHovered {
                HStack(spacing: 0) {
                    IconButton(symbol: playing.isPlaying ? "pause.fill" : "play.fill", size: 14, width: 28, label: playing.isPlaying ? "Pause" : "Play") { playing.playPause() }
                    IconButton(symbol: "forward.fill", size: 12, width: 28, label: "Next") { playing.next() }
                }
                .transition(.opacity)
            } else {
                Waveform(isPlaying: playing.isPlaying).frame(width: 18, height: 14).opacity(0.85).padding(.trailing, 6).transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .padding(.leading, 9).padding(.trailing, 8)
        .frame(width: 240, height: 43)
    }

    private var sidePill: some View {
        let playing = model.nowPlaying
        return VStack(spacing: 9) {
            Button(action: open) { Cover(image: playing.artwork, side: 32, radius: 8) }.buttonStyle(PressStyle()).accessibilityLabel("Open the queue")
            if isHovered {
                IconButton(symbol: playing.isPlaying ? "pause.fill" : "play.fill", size: 14, width: 30, label: playing.isPlaying ? "Pause" : "Play") { playing.playPause() }
                IconButton(symbol: "forward.fill", size: 12, width: 30, label: "Next") { playing.next() }
            } else {
                Waveform(isPlaying: playing.isPlaying).frame(width: 18, height: 14).padding(.vertical, 8)
            }
        }
        .foregroundStyle(.white)
        .padding(.vertical, 7)
        .frame(width: 44)
    }
}
