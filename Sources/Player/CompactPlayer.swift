import SwiftUI

enum PlayerTab: Hashable { case none, songs, playlists, queue }

/// The small player: the song, any other apps, then search and the queue. The island, the Dock,
/// the menu bar and the floating player all open into this.
struct CompactPlayer: View {
    static let width: CGFloat = 340
    @Binding var tab: PlayerTab
    /// Where the cover leads, if anywhere.
    var onCover: (() -> Void)?
    var width = CompactPlayer.width
    var titleHasMenu = true
    @Environment(AppModel.self) private var model

    var body: some View {
        let playing = model.nowPlaying
        VStack(spacing: 0) {
            if let track = playing.track {
                VStack(spacing: 11) {
                    HStack(spacing: 14) {
                        Button { onCover?() } label: { Cover(image: playing.artwork, side: 62, radius: 14, appID: track.appID) }
                            .buttonStyle(PressStyle()).disabled(onCover == nil).accessibilityLabel("Large player")
                        SongTitle(track: track, hasMenu: titleHasMenu)
                        .id(track.id).transition(.blurReplace)
                        Spacer(minLength: 6)
                        Waveform(isPlaying: playing.isPlaying).frame(width: 20, height: 18).opacity(0.85)
                    }
                    Scrubber()
                    HStack {
                        // While searching, shuffle takes the star's place and the star moves over.
                        if isSearching || playing.current?.isFavorite == nil { slot(playing.current?.isShuffling != nil) { ShuffleButton() } } else { FavoriteButton() }
                        Spacer()
                        Transport()
                        Spacer()
                        if isSearching, playing.current?.isFavorite != nil { FavoriteButton() } else { OutputButton() }
                    }
                }
                .padding(.horizontal, 17).padding(.top, 17).padding(.bottom, 12)
            } else {
                HStack(spacing: 14) {
                    Cover(side: 46, radius: 11)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Nothing playing").font(.system(size: 14.5, weight: .semibold))
                        Text("Start a song, or search for one.").font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                }
                .padding(17)
            }
            ForEach(playing.sessions.dropFirst()) { session in
                Hairline()
                SessionRow(session: session)
            }
            Hairline()
            SearchBar(tab: $tab).padding(.horizontal, 14).padding(.vertical, 12)
            if tab == .queue { QueueList() } else if isSearching { SearchResults() }
        }
        .foregroundStyle(.white)
        .frame(width: width)
        .animation(.smooth(duration: 0.35), value: playing.track?.id)
        .animation(.smooth(duration: 0.35), value: playing.sessions.count)
        .animation(.smooth(duration: 0.35), value: tab)
        .animation(.smooth(duration: 0.3), value: model.search.results.count)
    }

    private var isSearching: Bool { tab == .songs || tab == .playlists }

    @ViewBuilder private func slot(_ shown: Bool, @ViewBuilder content: () -> some View) -> some View {
        if shown { content() } else { Color.clear.frame(width: 40, height: 30) }
    }
}

/// The search field, and what it looks through.
struct SearchBar: View {
    @Binding var tab: PlayerTab
    var showsQueue = true
    @Environment(AppModel.self) private var model
    @FocusState private var isTyping: Bool
    private var isSearching: Bool { tab == .songs || tab == .playlists }

    var body: some View {
        bar
            .background(KeyboardClaim(isWanted: isTyping))
            .onAppear { if isSearching { isTyping = true } }
            .onChange(of: tab) { _, _ in if isSearching { isTyping = true } }
    }

    private var bar: some View {
        @Bindable var search = model.search
        return HStack(spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                TextField("Search", text: $search.text)
                    .textFieldStyle(.plain).font(.system(size: 14, weight: .medium)).focused($isTyping)
                    .onChange(of: isTyping) { _, typing in if typing, !isSearching { select(.songs) } }
                    .onSubmit { if let first = search.results.first { search.open(first) } }
                if search.isSearching { ProgressView().controlSize(.mini) }
                if !search.text.isEmpty {
                    Button { search.text = "" } label: { Image(systemName: "xmark.circle.fill").font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)) }
                        .buttonStyle(.plain).accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 13)
            .frame(height: 36)
            .background(.black.opacity(0.3), in: .capsule)
            .overlay { Capsule().strokeBorder(focusColor.opacity(isTyping ? 0.75 : 0), lineWidth: 1.5) }

            HStack(spacing: 0) {
                tabButton(.songs, "music.note", "Songs")
                tabButton(.playlists, "music.note.list", "Playlists")
                if showsQueue { tabButton(.queue, "list.bullet", "Up next") }
            }
            .padding(3)
            .background(.black.opacity(0.26), in: .capsule)
        }
    }

    private var focusColor: Color { Color(nsColor: model.nowPlaying.glowColor ?? .white) }

    private func select(_ next: PlayerTab) {
        tab = next
        if next == .songs { model.search.scope = .songs }
        if next == .playlists { model.search.scope = .playlists }
        if next == .queue { isTyping = false }
    }

    private func tabButton(_ value: PlayerTab, _ symbol: String, _ label: String) -> some View {
        Button { select(tab == value ? .none : value) } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold))
                .frame(width: 33, height: 30)
                .background(.white.opacity(tab == value ? 0.16 : 0), in: .capsule)
                .overlay { Capsule().strokeBorder(.white.opacity(tab == value ? 0.22 : 0), lineWidth: 0.75) }
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .foregroundStyle(.white.opacity(tab == value ? 1 : 0.55))
        .accessibilityLabel(label).accessibilityAddTraits(tab == value ? .isSelected : []).help(label)
    }
}

struct SearchResults: View {
    var height: CGFloat = 290
    @Environment(AppModel.self) private var model

    var body: some View {
        let search = model.search
        VStack(spacing: 0) {
            if let message = search.problem ?? search.message, !search.text.isEmpty {
                Text(message).font(.system(size: 12.5)).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).padding(.horizontal, 17).padding(.top, 2).padding(.bottom, 12)
            }
            if !search.results.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(search.results) { result in
                            SongRow(image: search.images[result.id], title: result.title, detail: result.detail,
                                    symbol: "play.fill", isCurrent: isCurrent(result),
                                    isStarting: search.starting == result.id, isAdded: search.added == result.id, hint: "Play", result: result) { search.open(result) }
                                .onAppear { search.loadImage(for: result) }
                        }
                    }
                    .padding(.bottom, 10)
                }
                .scrollIndicators(.never)
                .frame(height: min(CGFloat(search.results.count) * 62 + 10, height))
            }
        }
    }

    private func isCurrent(_ result: MusicSearch.Result) -> Bool {
        guard let track = model.nowPlaying.track else { return false }
        return result.title == track.title && TrackMatch.matches(title: result.title, artist: result.detail, track)
    }
}

/// What plays after this song.
struct QueueList: View {
    var height: CGFloat = 236
    /// Takes only the room it needs.
    var fits = true
    @Environment(AppModel.self) private var model
    var body: some View {
        let search = model.search
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let message = search.problem ?? search.queueMessage {
                    Text(message).font(.system(size: 12)).foregroundStyle(.white.opacity(0.6)).padding(.horizontal, 17).padding(.vertical, 8)
                }
                ForEach(search.queue) { item in
                    SongRow(image: search.images[item.id], title: item.title, detail: item.detail, symbol: "play.fill", isCurrent: false, isStarting: search.starting == item.id, hint: "Play", result: item, isQueued: true) { search.playFromQueue(item) }
                        .onAppear { search.loadImage(for: item) }
                }
            }
            .padding(.bottom, 10)
        }
        .scrollIndicators(.never)
        .frame(height: fits ? min(height, CGFloat(search.queue.count) * 62 + (search.queueMessage == nil ? 10 : 42)) : height)
        .task(id: model.nowPlaying.track?.id) { await model.loadQueue() }
    }
}

struct SongRow: View {
    let image: NSImage?
    let title: String
    let detail: String
    let symbol: String
    let isCurrent: Bool
    var isStarting = false
    var isAdded = false
    let hint: String
    var result: MusicSearch.Result?
    var isQueued = false
    let action: () -> Void
    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    private var canQueue: Bool {
        guard !isQueued, !isCurrent, !isStarting, let result, model.nowPlaying.track?.player == .music else { return false }
        if case .playlist = result { return false }
        return true
    }

    var body: some View {
        Button(action: isCurrent ? { model.nowPlaying.playPause() } : action) {
            HStack(spacing: 12) {
                Cover(image: image, side: 44, radius: 9)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    Text(detail).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                if isCurrent { Waveform(isPlaying: model.nowPlaying.isPlaying, color: model.nowPlaying.glowColor ?? .white).frame(width: 20, height: 17) }
                // Room for the button laid over it.
                if canQueue, isHovered || isAdded { Color.clear.frame(width: 28, height: 28) }
                if isStarting { ProgressView().controlSize(.small).frame(width: 32, height: 32) } else {
                    Image(systemName: isCurrent ? (model.nowPlaying.isPlaying ? "pause.fill" : "play.fill") : symbol)
                        .font(.system(size: 15, weight: .semibold)).frame(width: 32, height: 32)
                        .background(.white.opacity(isHovered || isCurrent ? 0.13 : 0), in: .circle)
                }
            }
            .padding(.horizontal, 17).padding(.vertical, 9)
            .background(.white.opacity(isHovered ? 0.05 : 0))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if canQueue, isHovered || isAdded, let result {
                IconButton(symbol: isAdded ? "checkmark" : "text.line.first.and.arrowtriangle.forward", size: 14, width: 30, dim: isAdded ? 1 : 0.8, label: isAdded ? "Plays next" : "Play next") { model.search.playNext(result) }
                    .padding(.trailing, 58)
            }
        }
        .contextMenu {
            Button("Play Now", systemImage: "play") { action() }
            if canQueue, let result { Button("Play Next", systemImage: "text.line.first.and.arrowtriangle.forward") { model.search.playNext(result) } }
            if case .catalog(let hit) = result {
                Divider()
                Button("Copy Link", systemImage: "link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(hit.page.absoluteString, forType: .string) }
                ShareLink(item: hit.page)
            }
        }
        .onHover { isHovered = $0 }
        .accessibilityHint(hint).help(hint)
    }
}
