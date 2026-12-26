import SwiftUI

/// Where the floating player is: its own top left corner, not its window's.
enum FloatingPlace {
    enum Corner: String, CaseIterable, Identifiable {
        case topLeft = "Top Left", topRight = "Top Right", bottomLeft = "Bottom Left", bottomRight = "Bottom Right"
        var id: Self { self }
        var isRight: Bool { self == .topRight || self == .bottomRight }
        var isBottom: Bool { self == .bottomLeft || self == .bottomRight }
    }

    static let margin: CGFloat = 8

    /// The nearest place where all of its width shows, and its top.
    static func clamped(_ point: CGPoint, width: CGFloat, in area: CGRect) -> CGPoint {
        CGPoint(x: max(min(point.x, area.maxX - width - margin), area.minX + margin), y: max(min(point.y, area.maxY - margin), area.minY + 120))
    }
}

struct FloatingPlayerView: View {
    /// Tall and clear, so lists can open without the window having to follow.
    static let height: CGFloat = 960
    /// Where the player sits inside its window.
    static let inset: CGFloat = 26
    static func widths(_ style: FloatingStyle) -> ClosedRange<Double> { style == .art ? 230...460 : 300...520 }
    static func standardWidth(_ style: FloatingStyle) -> Double { style == .art ? 286 : 340 }

    @Environment(AppModel.self) private var model
    @State private var tab = PlayerTab.none
    @State private var isHovered = false
    /// The width while the corner is being dragged. Saved once it is let go.
    @State private var dragged: Double?

    var body: some View {
        @Bindable var p = model.preferences
        let v = p.values, isArt = v.floatingStyle == .art
        let width = dragged ?? v.floatingWidth
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        Group {
            if isArt { ArtPlayer(page: $p.values.floatingPage, width: width) { style(.compact) }.transition(.blurReplace) }
            else { CompactPlayer(tab: $tab, onCover: { style(.art) }, width: width, titleHasMenu: false).transition(.blurReplace) }
        }
        .background { SoundGlow().frame(maxHeight: isArt ? 230 : 150).frame(maxHeight: .infinity, alignment: .bottom).clipShape(shape) }
        .background { if isArt, v.floatingPage != .art { ArtWash().transition(.opacity) } }
        .clipShape(shape)
        .playerGlass(shape, look: v.glass, tint: model.nowPlaying.artworkTint)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { model.players.floatingHeight = $0 }
        .contentShape(shape)
        .gesture(WindowDragGesture(), isEnabled: !v.floatingLocked)
        .contextMenu { FloatingMenu() }
        .overlay(alignment: .topLeading) {
            if isHovered {
                Button { model.preferences.values.floatingPlayer = false } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).frame(width: 22, height: 22).contentShape(.circle)
                }
                .buttonStyle(PressStyle()).foregroundStyle(.white)
                .glassEffect(.regular.tint(.black.opacity(0.4)), in: .circle).offset(x: -5, y: -5).transition(.opacity.combined(with: .scale(0.7))).accessibilityLabel("Close player")
            }
        }
        .overlay(alignment: .bottomTrailing) { if !v.floatingLocked { corner(v.floatingStyle, width).opacity(isHovered || dragged != nil ? 1 : 0) } }
        .background(HoverArea { isHovered = $0 }.padding(-8))
        .padding(Self.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .ignoresSafeArea()
        .animation(.spring(duration: 0.5, bounce: 0.14), value: isArt)
        .animation(.smooth(duration: 0.45), value: v.floatingPage)
        .animation(dragged == nil ? .smooth(duration: 0.35) : nil, value: width)
        .animation(.easeOut(duration: 0.18), value: isHovered)
        .onAppear { if model.preferences.values.floatingQueue { tab = .queue } }
        .onChange(of: tab) { _, tab in
            // Opens as it was left, though never in the middle of a search.
            if tab == .queue || tab == .none { model.preferences.values.floatingQueue = tab == .queue }
        }
        .onReceive(NotificationCenter.default.publisher(for: .searchMusic)) { _ in style(.compact); tab = .songs }
        #if DEBUG
        .onAppear {
            let a = CommandLine.arguments
            if a.contains("--lyrics") { model.preferences.values.floatingPage = .lyrics }
            if a.contains("--queue") { model.preferences.values.floatingPage = .queue; tab = .queue }
            if let i = a.firstIndex(of: "--search"), i + 1 < a.count { tab = .songs; model.search.text = a[i + 1] }
        }
        #endif
    }

    /// The rounded corner itself is the handle.
    private func corner(_ style: FloatingStyle, _ width: Double) -> some View {
        Path { p in p.addArc(center: CGPoint(x: 8, y: 8), radius: 22, startAngle: .degrees(12), endAngle: .degrees(78), clockwise: false) }
            .stroke(.white.opacity(dragged == nil ? 0.55 : 0.95), style: .init(lineWidth: 3.5, lineCap: .round))
            .frame(width: 34, height: 34)
            .contentShape(.rect)
            .pointerStyle(.frameResize(position: .bottomTrailing))
            .highPriorityGesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { drag in
                    let start = model.preferences.values.floatingWidth, range = Self.widths(style)
                    // Large art grows both ways, so either direction counts.
                    let change = style == .art && abs(drag.translation.height) > abs(drag.translation.width) ? drag.translation.height : drag.translation.width
                    let width = min(max(start + change, range.lowerBound), range.upperBound)
                    dragged = width
                    model.players.fitFloating(width)
                }
                .onEnded { _ in
                    if let dragged { model.preferences.values.floatingWidth = dragged }
                    dragged = nil
                })
            .onTapGesture(count: 2) { model.preferences.values.floatingWidth = Self.standardWidth(style) }
            .help("Drag to resize. Double-click for the usual size.")
            .accessibilityLabel("Resize player")
    }

    private func style(_ style: FloatingStyle) { model.preferences.values.floatingStyle = style }
}

extension SettingsValues {
    /// Each style keeps a size of its own.
    var floatingWidth: Double {
        get { floatingStyle == .art ? floatingArtWidth : floatingCompactWidth }
        set { if floatingStyle == .art { floatingArtWidth = newValue } else { floatingCompactWidth = newValue } }
    }
}

/// What right-clicking the floating player offers, and its ⋯ button.
struct FloatingMenu: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var p = model.preferences
        let playing = model.nowPlaying, style = p.values.floatingStyle, range = FloatingPlayerView.widths(style), usual = FloatingPlayerView.standardWidth(style)
        Picker("Style", selection: $p.values.floatingStyle) {
            Label("Large Art", systemImage: "square.fill").tag(FloatingStyle.art)
            Label("Compact", systemImage: "rectangle.fill").tag(FloatingStyle.compact)
        }
        .pickerStyle(.inline)
        Picker("Size", selection: Binding(get: { p.values.floatingWidth }, set: { p.values.floatingWidth = $0 })) {
            Text("Small").tag(range.lowerBound)
            Text("Medium").tag(usual)
            Text("Large").tag(((usual + range.upperBound) / 2).rounded())
            Text("Extra Large").tag(range.upperBound)
        }
        Menu("Move To") { ForEach(FloatingPlace.Corner.allCases) { corner in Button(corner.rawValue) { model.players.moveFloating(to: corner) } } }
        Divider()
        Toggle("Lock Position", isOn: $p.values.floatingLocked)
        Toggle("Keep on Top", isOn: $p.values.floatingOnTop)
        Divider()
        if playing.current?.isShuffling != nil { Button("Shuffle", systemImage: "shuffle") { playing.toggleShuffle() } }
        if let mode = playing.current?.repeats { Button(mode == .off ? "Repeat All" : mode == .all ? "Repeat This Song" : "Turn Repeat Off", systemImage: mode == .one ? "repeat.1" : "repeat") { playing.cycleRepeat() } }
        if let track = playing.track { Menu("Song") { SongMenu(track: track) } }
        ForEach(playing.sessions.dropFirst()) { session in Button("Show “\(session.track.title)”") { playing.choose(session) } }
        Divider()
        Button("Settings…", systemImage: "gearshape") { model.openSettings(.players) }
        Button("Close Player", systemImage: "xmark") { p.values.floatingPlayer = false }
    }
}

extension Notification.Name { static let searchMusic = Notification.Name("overture.searchMusic") }
