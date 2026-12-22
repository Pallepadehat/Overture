import SwiftUI

/// Where the notch is, or where one would be on a display without it.
struct NotchGeometry: Equatable {
    var width: CGFloat
    var height: CGFloat
    var isReal: Bool

    init(_ screen: NSScreen) {
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            self.init(width: right.minX - left.maxX, height: screen.safeAreaInsets.top, isReal: true)
        } else {
            self.init(width: 120, height: min(max(screen.frame.maxY - screen.visibleFrame.maxY, 24), 32), isReal: false)
        }
    }
    init(width: CGFloat, height: CGFloat, isReal: Bool) { self.width = width; self.height = height; self.isReal = isReal }
}

/// Square with the top edge of the display, flaring into it the way the notch does.
struct NotchShape: Shape {
    var flare: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> { get { .init(flare, radius) } set { flare = newValue.first; radius = newValue.second } }

    func path(in r: CGRect) -> Path {
        let f = min(flare, r.width / 4), c = min(radius, (r.width - 2 * f) / 2, max(0, r.height - f))
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.minX + f, y: r.minY + f), control: CGPoint(x: r.minX + f, y: r.minY))
        p.addLine(to: CGPoint(x: r.minX + f, y: r.maxY - c))
        p.addRelativeArc(center: CGPoint(x: r.minX + f + c, y: r.maxY - c), radius: c, startAngle: .degrees(180), delta: .degrees(-90))
        p.addLine(to: CGPoint(x: r.maxX - f - c, y: r.maxY))
        p.addRelativeArc(center: CGPoint(x: r.maxX - f - c, y: r.maxY - c), radius: c, startAngle: .degrees(90), delta: .degrees(-90))
        p.addLine(to: CGPoint(x: r.maxX - f, y: r.minY + f))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: r.maxX - f, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// One black shape that grows out of the notch. The cover and the waveform travel with it, and the
/// rest of the player comes into focus behind them.
struct IslandView: View {
    static let window = CGSize(width: 440, height: 760)
    private static let width: CGFloat = 336
    let notch: NotchGeometry
    let name: String
    @Environment(AppModel.self) private var model
    @State private var isOpen = false
    @State private var isHovered = false
    @State private var isPeeking = false
    /// Glass is only worth its cost while there is any to see.
    @State private var hasGlass = false
    @State private var contentHeight: CGFloat = 168
    @State private var tab = PlayerTab.none
    @State private var pending: Task<Void, Never>?
    @State private var peek: Task<Void, Never>?

    private var flare: CGFloat { isOpen ? 16 : 6 }
    private var wing: CGFloat { notch.height + 8 }
    private var closedWidth: CGFloat { notch.width + wing * 2 + 12 - (notch.isReal ? 0 : 30) }
    private var size: CGSize {
        if isOpen { return CGSize(width: Self.width + flare * 2, height: contentHeight) }
        return CGSize(width: closedWidth + (isHovered ? 12 : 0) + (isPeeking ? 34 : 0), height: notch.height + (isPeeking ? 27 : isHovered ? 5 : 0))
    }

    var body: some View {
        let playing = model.nowPlaying, hasSong = playing.track != nil
        let shape = NotchShape(flare: flare, radius: isOpen ? 36 : isPeeking ? 17 : 11)
        ZStack(alignment: .top) {
            if isOpen {
                content
                    .fixedSize()
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in withAnimation(Self.grow) { contentHeight = height } }
                    .transition(.asymmetric(
                        insertion: .modifier(active: OutOfFocus(amount: 1), identity: OutOfFocus(amount: 0)).animation(.smooth(duration: 0.38).delay(0.07)),
                        removal: .modifier(active: OutOfFocus(amount: 1), identity: OutOfFocus(amount: 0)).animation(.easeOut(duration: 0.16))))
            }
            if isPeeking, !isOpen, let track = playing.track {
                HStack(spacing: 5) {
                    Text(track.title).fontWeight(.semibold)
                    Text(track.artist).foregroundStyle(.white.opacity(0.6))
                }
                .font(.system(size: 12)).lineLimit(1).padding(.horizontal, 20).padding(.top, notch.height + 3)
                .transition(.blurReplace)
            }
            travellers
        }
        .foregroundStyle(.white)
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        .background { surface(shape) }
        .contentShape(shape)
        .onTapGesture { if !isOpen { open() } }
        .background(HoverArea(action: hover))
        .opacity(hasSong ? 1 : 0)
        .allowsHitTesting(hasSong)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .animation(.smooth, value: hasSong)
        .onChange(of: playing.track?.id) { _, id in if id != nil { announce() } else { close() } }
        .onChange(of: isOpen) { _, open in playing.setWatched(open, by: name) }
        .onReceive(NotificationCenter.default.publisher(for: .closePlayers)) { _ in close() }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("--island") { Task { try? await Task.sleep(for: .seconds(1)); open() } } }
        #endif
    }

    /// Solid black where it meets the notch, clearing into glass towards the bottom.
    private func surface(_ shape: NotchShape) -> some View {
        ZStack {
            if hasGlass { Color.clear.glassEffect(.clear.tint(.black.opacity(0.2)), in: shape) }
            LinearGradient(stops: [
                .init(color: .black, location: 0), .init(color: .black, location: 0.42), .init(color: .black.opacity(0.86), location: 0.58),
                .init(color: .black.opacity(0.52), location: 0.8), .init(color: .black.opacity(0.26), location: 1),
            ], startPoint: .top, endPoint: .bottom).clipShape(shape)
            SoundGlow(scale: 0.6).frame(height: 110).frame(maxHeight: .infinity, alignment: .bottom).clipShape(shape).opacity(isOpen ? 1 : 0)
            shape.fill(.black).opacity(isOpen ? 0 : 1)
        }
    }

    /// The two things that are there both small and large.
    private var travellers: some View {
        let playing = model.nowPlaying, side = isOpen ? 54 : notch.height - 10
        let coverX = isOpen ? flare + 17 : flare + (wing - side) / 2, coverY = isOpen ? openTop : 5
        let wave = isOpen ? CGSize(width: 20, height: 17) : CGSize(width: 17, height: 14)
        let waveX = isOpen ? flare + 19 : flare + (wing - wave.width) / 2, waveY = isOpen ? openTop + (54 - wave.height) / 2 : (notch.height - wave.height) / 2
        return ZStack {
            Cover(image: playing.artwork, side: side, radius: isOpen ? 13 : 6)
                .padding(.leading, coverX).padding(.top, coverY)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Waveform(isPlaying: playing.isPlaying, color: playing.glowColor ?? .white)
                .frame(width: wave.width, height: wave.height)
                .padding(.trailing, waveX).padding(.top, waveY)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .allowsHitTesting(false)
    }

    private var openTop: CGFloat { notch.isReal ? notch.height + 1 : 17 }

    private var content: some View {
        let playing = model.nowPlaying, isSearching = tab != .none
        return VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(playing.track?.title ?? "").font(.system(size: 15, weight: .semibold))
                        Text(playing.track?.artist ?? "").font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.55))
                    }
                    .lineLimit(1)
                    .id(playing.track?.id).transition(.blurReplace)
                    Spacer(minLength: 6)
                    IconButton(symbol: isSearching ? "chevron.up" : "magnifyingglass", size: 13, width: 30, dim: 0.5, label: isSearching ? "Close search" : "Search") {
                        withAnimation(Self.grow) { tab = isSearching ? .none : .songs }
                    }
                }
                .padding(.leading, 68).padding(.trailing, 30)
                .frame(height: 54)
                Scrubber(showsTotal: true)
                HStack {
                    if playing.current?.isFavorite != nil { FavoriteButton().frame(width: 35, height: 35).background(.white.opacity(0.1), in: .circle) } else { Color.clear.frame(width: 34, height: 34) }
                    Spacer()
                    Transport(spacing: 16, big: 26)
                    Spacer()
                    OutputButton().frame(width: 35, height: 35).background(.white.opacity(0.1), in: .circle)
                }
            }
            .padding(.horizontal, 17).padding(.top, openTop).padding(.bottom, 15)
            ForEach(playing.sessions.dropFirst()) { session in
                Hairline()
                SessionRow(session: session)
            }
            if isSearching {
                Hairline()
                SearchBar(tab: $tab).padding(.horizontal, 14).padding(.vertical, 12)
                if tab == .queue { QueueList() } else { SearchResults() }
            }
        }
        .frame(width: Self.width)
        .animation(Self.grow, value: playing.sessions.count)
        .animation(Self.grow, value: tab)
    }

    // MARK: Motion

    /// Quick to leave, with a little life as it settles. Closing has none, so it never looks loose.
    private static let grow = Animation.spring(duration: 0.5, bounce: 0.24)
    private static let shrink = Animation.spring(duration: 0.4, bounce: 0.06)

    private func hover(_ inside: Bool) {
        withAnimation(.spring(duration: 0.3, bounce: 0.35)) { isHovered = inside }
        pending?.cancel()
        // A short wait either way, so passing by doesn't open it and a slip doesn't close it.
        pending = Task {
            try? await Task.sleep(for: .milliseconds(inside ? 120 : 300))
            guard !Task.isCancelled else { return }
            if inside { open() } else if tab != .songs, tab != .playlists { close() }
        }
    }

    private func open() {
        guard !isOpen, model.nowPlaying.track != nil else { return }
        peek?.cancel()
        hasGlass = true
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(Self.grow) { isPeeking = false; isOpen = true }
    }

    private func close() {
        guard isOpen else { return }
        withAnimation(Self.shrink) { isOpen = false } completion: {
            if !isOpen { hasGlass = false; tab = .none }
        }
    }

    private func announce() {
        guard model.preferences.values.islandPeek, !isOpen else { return }
        peek?.cancel()
        peek = Task {
            withAnimation(Self.grow) { isPeeking = true }
            try? await Task.sleep(for: .seconds(2.6))
            if !Task.isCancelled { withAnimation(Self.shrink) { isPeeking = false } }
        }
    }
}

/// Content coming into focus as the island opens around it.
private struct OutOfFocus: ViewModifier {
    let amount: CGFloat
    func body(content: Content) -> some View {
        content.blur(radius: amount * 9).opacity(1 - amount).scaleEffect(1 - amount * 0.16, anchor: .top)
    }
}

extension Notification.Name { static let closePlayers = Notification.Name("overture.closePlayers") }
