import SwiftUI

/// Where the notch is. On a display without one, the island is a pill of its own, floating just
/// below the edge.
struct NotchGeometry: Equatable {
    var width: CGFloat
    var height: CGFloat
    var isReal: Bool
    /// The gap above a floating island.
    var top: CGFloat { isReal ? 0 : 2 }

    static var hasNotch: Bool { NSScreen.screens.contains { NotchGeometry($0).isReal } }

    init(_ screen: NSScreen) {
        #if DEBUG
        if CommandLine.arguments.contains("--notch") { self.init(width: 185, height: 32, isReal: true); return }
        #endif
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            self.init(width: right.minX - left.maxX, height: screen.safeAreaInsets.top, isReal: true)
        } else {
            // As tall as the menu bar. Any more hangs over the windows below; any less hides the cover.
            self.init(width: 96, height: 30, isReal: false)
        }
    }
    init(width: CGFloat, height: CGFloat, isReal: Bool) { self.width = width; self.height = height; self.isReal = isReal }
}

/// Square with the top edge of the display, flaring into it the way the notch does. Floating, it
/// is rounded all the way around instead, and a pill whenever it is small.
struct NotchShape: InsettableShape {
    var isFloating = false
    var inset: CGFloat = 0
    var flare: CGFloat
    var radius: CGFloat
    var animatableData: AnimatablePair<CGFloat, CGFloat> { get { .init(flare, radius) } set { flare = newValue.first; radius = newValue.second } }

    func inset(by amount: CGFloat) -> NotchShape { var shape = self; shape.inset += amount; return shape }

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        if isFloating { return Path(roundedRect: r, cornerRadius: max(0, min(radius - inset, r.width / 2, r.height / 2)), style: .continuous) }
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

/// One black shape that grows out of the notch, or out of a pill where there is none. The cover and the waveform travel with it, and the
/// rest of the player comes into focus behind them.
struct IslandView: View {
    static let window = CGSize(width: 700, height: 760)
    private var width: CGFloat { notch.isReal ? 336 : 356 }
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

    private var flare: CGFloat { !notch.isReal ? 0 : isOpen ? 16 : 6 }
    private var wing: CGFloat { notch.height + 8 }
    private var closedWidth: CGFloat { notch.width + wing * 2 + (notch.isReal ? 12 : 0) }
    private var size: CGSize {
        // A floating island swells out of a dot when the music starts, and back into one.
        if !notch.isReal, model.nowPlaying.track == nil { return CGSize(width: notch.height, height: notch.height) }
        if isOpen { return CGSize(width: width + flare * 2, height: contentHeight) }
        // A new song is announced to the sides only. It never hangs down over what's below.
        return CGSize(width: isPeeking ? closedWidth + peekWidth : closedWidth + (isHovered ? 12 : 0), height: notch.height + (isHovered && !isPeeking ? notch.isReal ? 5 : 3 : 0))
    }

    // MARK: Announcing

    private var peekSize: CGFloat { notch.isReal ? 12 : 13 }
    private func width(_ text: String, atMost limit: CGFloat) -> CGFloat {
        min(ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: peekSize, weight: .semibold)]).width) + 2, limit)
    }
    /// Each side gets the same room, because the notch has to stay in the middle.
    private func sideWidth(_ track: Track) -> CGFloat { max(width(track.title, atMost: 150), width(track.artist, atMost: 150)) }
    private var peekWidth: CGFloat {
        guard let track = model.nowPlaying.track else { return 0 }
        if notch.isReal { return sideWidth(track) * 2 + 16 }
        // Without a notch the names share the middle, some of which is there already.
        let text = width(track.title, atMost: 230) + width(track.artist, atMost: 170) + 8 + 16
        return max(text - notch.width, 24)
    }

    private func announcement(_ track: Track) -> some View {
        Group {
            if notch.isReal {
                let side = sideWidth(track)
                HStack(spacing: 0) {
                    Text(track.title).fontWeight(.semibold).frame(width: side, alignment: .leading)
                    Spacer(minLength: notch.width)
                    Text(track.artist).foregroundStyle(.white.opacity(0.6)).frame(width: side, alignment: .trailing)
                }
            } else {
                HStack(spacing: 8) {
                    Text(track.title).fontWeight(.semibold).layoutPriority(1)
                    Text(track.artist).foregroundStyle(.white.opacity(0.6))
                }
            }
        }
        .font(.system(size: peekSize)).lineLimit(1)
        .padding(.horizontal, flare + wing + 2)
        .frame(height: notch.height)
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        let playing = model.nowPlaying, hasSong = playing.track != nil
        let floats = !notch.isReal
        let shape = NotchShape(isFloating: floats, flare: flare, radius: isOpen ? floats ? 42 : 36 : floats ? 60 : 11)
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
                announcement(track)
                    .id(track.id)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.28).delay(0.14)), removal: .opacity.animation(.easeOut(duration: 0.12))))
            }
            travellers
        }
        .foregroundStyle(.white)
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(shape)
        .background { surface(shape) }
        .contentShape(shape)
        .scaleEffect(floats && !hasSong ? 0.3 : 1)
        .padding(.top, notch.top)
        .onTapGesture { if !isOpen { open() } }
        .background(HoverArea(action: hover))
        .opacity(hasSong ? 1 : 0)
        .allowsHitTesting(hasSong)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .animation(floats ? Self.grow : .smooth, value: hasSong)
        .onChange(of: playing.track?.id) { _, id in if id != nil { announce() } else { close() } }
        .onChange(of: isOpen) { _, open in playing.setWatched(open, by: name) }
        .onReceive(NotificationCenter.default.publisher(for: .closePlayers)) { _ in close() }
        #if DEBUG
        .onAppear { if CommandLine.arguments.contains("--island") { Task { try? await Task.sleep(for: .seconds(1)); open() } } }
        #endif
    }

    @ViewBuilder private func surface(_ shape: NotchShape) -> some View {
        if notch.isReal { hanging(shape) } else { floating(shape) }
    }

    /// Black all through, with only a breath of the cover's colour, and an edge to hold it against
    /// dark wallpapers.
    private func floating(_ shape: NotchShape) -> some View {
        ZStack {
            shape.fill(.black).shadow(color: .black.opacity(isOpen ? 0.45 : 0.22), radius: isOpen ? 22 : 4, y: isOpen ? 10 : 1)
            if isOpen { SoundGlow(scale: 0.5).frame(height: 90).frame(maxHeight: .infinity, alignment: .bottom).clipShape(shape).transition(.opacity) }
            shape.strokeBorder(.white.opacity(isOpen ? 0.12 : 0.08), lineWidth: 0.5)
        }
    }

    /// Solid black where it meets the notch, clearing into glass towards the bottom.
    private func hanging(_ shape: NotchShape) -> some View {
        ZStack {
            if hasGlass { Color.clear.glassEffect(.clear.tint(.black.opacity(0.2)), in: shape) }
            LinearGradient(stops: [
                .init(color: .black, location: 0), .init(color: .black, location: 0.4), .init(color: .black.opacity(0.8), location: 0.54),
                .init(color: .black.opacity(0.36), location: 0.76), .init(color: .black.opacity(0.1), location: 1),
            ], startPoint: .top, endPoint: .bottom).clipShape(shape)
            SoundGlow(scale: 0.6).frame(height: 110).frame(maxHeight: .infinity, alignment: .bottom).clipShape(shape).opacity(isOpen ? 1 : 0)
            shape.fill(.black).opacity(isOpen ? 0 : 1)
        }
    }

    /// The two things that are there both small and large.
    private var travellers: some View {
        let playing = model.nowPlaying, side = isOpen ? 54 : notch.height - (notch.isReal ? 10 : 8)
        let coverX = isOpen ? flare + edge : flare + (wing - side) / 2, coverY = isOpen ? openTop : (notch.height - side) / 2
        let wave = isOpen ? CGSize(width: 20, height: 17) : notch.isReal ? CGSize(width: 17, height: 14) : CGSize(width: 20, height: 16)
        let waveX = isOpen ? flare + edge + 2 : flare + (wing - wave.width) / 2, waveY = isOpen ? openTop + (54 - wave.height) / 2 : (notch.height - wave.height) / 2
        return ZStack {
            Cover(image: playing.artwork, side: side, radius: isOpen ? notch.isReal ? 13 : 16 : notch.isReal ? 6 : 7)
                .padding(.leading, coverX).padding(.top, coverY)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Waveform(isPlaying: playing.isPlaying, color: playing.glowColor ?? .white)
                .frame(width: wave.width, height: wave.height)
                .padding(.trailing, waveX).padding(.top, waveY)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .allowsHitTesting(false)
    }

    private var openTop: CGFloat { notch.isReal ? notch.height + 1 : 19 }
    /// Rounder corners need more room inside them.
    private var edge: CGFloat { notch.isReal ? 17 : 21 }

    private var content: some View {
        let playing = model.nowPlaying, isSearching = tab != .none
        return VStack(spacing: 0) {
            VStack(spacing: 10) {
                HStack(spacing: 0) {
                    Group { if let track = playing.track { SongTitle(track: track, size: 15) } }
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
            .padding(.horizontal, edge).padding(.top, openTop).padding(.bottom, notch.isReal ? 15 : 18)
            ForEach(playing.sessions.dropFirst()) { session in
                Hairline()
                SessionRow(session: session).padding(.horizontal, edge - 17).padding(.bottom, session.id == playing.sessions.last?.id && !notch.isReal && !isSearching ? 4 : 0)
            }
            if isSearching {
                Hairline()
                SearchBar(tab: $tab).padding(.horizontal, 14).padding(.vertical, 12)
                if tab == .queue { QueueList() } else { SearchResults() }
            }
        }
        .frame(width: width)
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
        hasGlass = notch.isReal
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(Self.grow) { isPeeking = false; isOpen = true }
    }

    private func close() {
        guard isOpen else { return }
        withAnimation(Self.shrink) { isOpen = false } completion: {
            // The queue stays open for next time. A search is over.
            if !isOpen { hasGlass = false; if tab != .queue { tab = .none } }
        }
    }

    private func announce() {
        guard model.preferences.values.islandPeek, !isOpen else { return }
        peek?.cancel()
        peek = Task {
            // Better a moment late than with the last song's cover.
            for _ in 0..<9 where model.nowPlaying.artworkTrack != model.nowPlaying.track?.id { try? await Task.sleep(for: .milliseconds(100)) }
            guard !Task.isCancelled, !isOpen else { return }
            withAnimation(Self.grow) { isPeeking = true }
            var stay = 3.0
            #if DEBUG
            if CommandLine.arguments.contains("--announce") { stay = 60 }
            #endif
            try? await Task.sleep(for: .seconds(stay))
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
