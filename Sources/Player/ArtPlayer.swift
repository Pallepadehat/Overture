import SwiftUI

/// The tall player: big art, or lyrics, or what plays next.
struct ArtPlayer: View {
    enum Page { case art, lyrics, queue }
    static let width: CGFloat = 286
    @Binding var page: Page
    let onCompact: () -> Void
    @Environment(AppModel.self) private var model
    @Namespace private var space

    var body: some View {
        let playing = model.nowPlaying
        VStack(spacing: 13) {
            if page == .art {
                Button(action: onCompact) { Cover(image: playing.artwork, side: Self.width - 36, radius: 20) }
                    .buttonStyle(PressStyle()).matchedGeometryEffect(id: "cover", in: space).accessibilityLabel("Compact player")
                titles.padding(.top, 2)
            } else {
                HStack(spacing: 11) {
                    Button { page = .art } label: { Cover(image: playing.artwork, side: 40, radius: 9) }
                        .buttonStyle(PressStyle()).matchedGeometryEffect(id: "cover", in: space).accessibilityLabel("Show art")
                    titles
                }
                Group {
                    if page == .queue { QueueList(height: 226, fits: false).padding(.horizontal, -18) } else { lyrics }
                }
                .frame(height: 226)
                .transition(.opacity)
            }
            Scrubber(isStacked: true)
            Transport(spacing: 12, big: 26)
            HStack {
                pageButton(.lyrics, "quote.bubble", "Lyrics")
                Spacer()
                if page == .lyrics, playing.currentLyrics != nil { timing } else { OutputButton() }
                Spacer()
                pageButton(.queue, "list.bullet", "Up next")
            }
        }
        .foregroundStyle(.white)
        .padding(18)
        .padding(.bottom, -4)
        .frame(width: Self.width)
        .animation(.smooth(duration: 0.45), value: page)
    }

    private var titles: some View {
        HStack(spacing: 6) {
            if let track = model.nowPlaying.track { SongTitle(track: track, size: 14.5) } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Nothing playing").font(.system(size: 14.5, weight: .semibold))
                    Text("Start a song to see it here").font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white.opacity(0.62))
                }
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            if model.nowPlaying.current?.isFavorite != nil { round { FavoriteButton() } }
            round { more }
        }
    }

    private func round(@ViewBuilder _ content: () -> some View) -> some View {
        content().scaleEffect(0.8).frame(width: 27, height: 27).background(.white.opacity(0.13), in: .circle)
    }

    private var more: some View {
        Menu {
            if model.nowPlaying.current?.isShuffling != nil { Button("Shuffle", systemImage: "shuffle") { model.nowPlaying.toggleShuffle() } }
            if let mode = model.nowPlaying.current?.repeats { Button(mode == .off ? "Repeat All" : mode == .all ? "Repeat This Song" : "Turn Repeat Off", systemImage: mode == .one ? "repeat.1" : "repeat") { model.nowPlaying.cycleRepeat() } }
            if let track = model.nowPlaying.track { Divider(); SongMenu(track: track); Divider() }
            ForEach(model.nowPlaying.sessions.dropFirst()) { session in
                Button("Show “\(session.track.title)”") { model.nowPlaying.choose(session) }
            }
            Divider()
            Button("Compact player", action: onCompact)
            Button("Settings…") { model.openSettings(.players) }
            Button("Close player") { model.preferences.values.floatingPlayer = false }
        } label: { Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).frame(width: 30, height: 30).contentShape(.rect) }
            .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden).accessibilityLabel("More")
    }

    @ViewBuilder private var lyrics: some View {
        if model.nowPlaying.currentLyrics != nil {
            LyricsPane(scale: 0.6)
        } else {
            Text(message).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6)).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var message: String {
        switch model.nowPlaying.lyrics {
        case .loading: "Finding lyrics…"
        case .failed: "Couldn’t reach LRCLIB."
        case .none: model.nowPlaying.track == nil ? "Nothing playing." : "Lyrics are turned off."
        default: "No synced lyrics for this one."
        }
    }

    /// Nudges lyrics that run early or late.
    private var timing: some View {
        HStack(spacing: 4) {
            IconButton(symbol: "minus", size: 11, width: 24, dim: 0.7, label: "Lyrics later") { model.nowPlaying.lyricsOffset -= 0.1 }
            Text(String(format: "%+.1f s", model.nowPlaying.lyricsOffset)).font(.system(size: 12, weight: .semibold).monospacedDigit()).foregroundStyle(.white.opacity(0.8)).frame(width: 46)
            IconButton(symbol: "plus", size: 11, width: 24, dim: 0.7, label: "Lyrics sooner") { model.nowPlaying.lyricsOffset += 0.1 }
        }
        .padding(.horizontal, 3)
        .background(.white.opacity(0.09), in: .capsule)
    }

    private func pageButton(_ value: Page, _ symbol: String, _ label: String) -> some View {
        let on = page == value
        return IconButton(symbol: on ? symbol.replacingOccurrences(of: "bubble", with: "bubble.fill") : symbol, size: 15, width: 38, dim: on ? 1 : 0.75, label: label) { page = on ? .art : value }
            .background(.white.opacity(on ? 0.14 : 0), in: .circle)
    }
}

/// The cover, blurred until only its colours are left. Rendered once per song.
struct ArtWash: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        if let image = model.nowPlaying.artwork {
            Color.clear
                .overlay { Image(nsImage: image).resizable().scaledToFill().frame(width: 80, height: 130).blur(radius: 14, opaque: true).drawingGroup().scaleEffect(5) }
                .overlay { Color.black.opacity(0.34) }
                .clipped()
                .opacity(0.72)
                .allowsHitTesting(false)
        }
    }
}
