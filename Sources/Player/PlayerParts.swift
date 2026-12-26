import SwiftUI

extension View {
    /// The glass every player is made of, in the look the user picked.
    func playerGlass(_ shape: some Shape, look: GlassLook, tint: NSColor?) -> some View {
        let glass: Glass = switch look {
        case .clear: .clear.tint(.black.opacity(0.36))
        case .tinted: .clear.tint(Color(nsColor: tint ?? .black).mix(with: .black, by: 0.55).opacity(0.5))
        case .dark: .regular.tint(.black.opacity(0.62))
        }
        return glassEffect(glass, in: shape)
    }
}

/// An album cover, with the app it plays from in the corner.
struct Cover: View {
    var image: NSImage?
    var side: CGFloat
    var radius: CGFloat
    var appID: String?

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().interpolation(.high).scaledToFill() }
            else {
                Color.white.opacity(0.09)
                Image(systemName: "music.note").font(.system(size: side * 0.36, weight: .medium)).foregroundStyle(.white.opacity(0.45))
            }
        }
        .frame(width: side, height: side)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5) }
        .overlay(alignment: .bottomLeading) {
            if let appID, let icon = AppIcons.icon(appID) {
                Image(nsImage: icon).resizable().frame(width: max(14, side * 0.26), height: max(14, side * 0.26)).padding(side * 0.05)
            }
        }
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    static func icon(_ id: String) -> NSImage? {
        if let icon = cache[id] { return icon }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache[id] = icon
        return icon
    }
}

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 17
    var width: CGFloat = 40
    var dim = 0.92
    let label: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace.downUp))
                .frame(width: width, height: max(30, size + 14))
                .background(.white.opacity(isHovered ? 0.1 : 0), in: .circle)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .foregroundStyle(.white.opacity(isHovered ? 1 : dim))
        .onHover { over in withAnimation(.easeOut(duration: 0.14)) { isHovered = over } }
        .accessibilityLabel(label)
        .help(label)
    }
}

struct FavoriteButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let on = model.nowPlaying.current?.isFavorite == true
        IconButton(symbol: on ? "star.fill" : "star", label: on ? "Remove from favourites" : "Add to favourites") { model.nowPlaying.toggleFavorite() }
    }
}

struct ShuffleButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let on = model.nowPlaying.current?.isShuffling == true
        IconButton(symbol: "shuffle", size: 15, dim: on ? 1 : 0.5, label: on ? "Turn shuffle off" : "Shuffle") { model.nowPlaying.toggleShuffle() }
            .overlay(alignment: .bottom) { Circle().fill(.white).frame(width: 3.5, height: 3.5).opacity(on ? 1 : 0) }
    }
}

struct RepeatButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let mode = model.nowPlaying.current?.repeats ?? .off
        IconButton(symbol: mode == .one ? "repeat.1" : "repeat", size: 15, dim: mode == .off ? 0.5 : 1, label: mode == .off ? "Repeat all" : mode == .all ? "Repeat this song" : "Turn repeat off") { model.nowPlaying.cycleRepeat() }
            .overlay(alignment: .bottom) { Circle().fill(.white).frame(width: 3.5, height: 3.5).opacity(mode == .off ? 0 : 1) }
    }
}

/// The song and who made it. Click for its page in Apple Music, right-click for more.
struct SongTitle: View {
    let track: Track
    var size: CGFloat = 15.5
    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    var body: some View {
        let isMusic = track.appID == Player.music.bundleID
        Button { model.nowPlaying.showInMusic() } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(track.title).font(.system(size: size, weight: .semibold)).underline(isHovered && isMusic, color: .white.opacity(0.5))
                    if track.store?.isExplicit == true { Image(systemName: "e.square.fill").font(.system(size: size * 0.72)).foregroundStyle(.white.opacity(0.5)).accessibilityLabel("Explicit") }
                }
                Text(track.artist).font(.system(size: size * 0.84, weight: .medium)).foregroundStyle(.white.opacity(0.62))
            }
            .lineLimit(1)
            .contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(!isMusic)
        .onHover { isHovered = $0 }
        .help(isMusic ? "Show in Apple Music" : track.title)
        .contextMenu { SongMenu(track: track) }
    }
}

struct SongMenu: View {
    let track: Track
    @Environment(AppModel.self) private var model
    var body: some View {
        if track.appID == Player.music.bundleID {
            Button("Show in Apple Music", systemImage: "music.note") { model.nowPlaying.showInMusic() }
            if let artist = track.store?.artistPage { Button("Go to Artist", systemImage: "music.microphone") { open(artist) } }
            if let link = track.store?.link {
                Button("Copy Link", systemImage: "link") { copy(link.absoluteString) }
                ShareLink(item: link)
            }
            Divider()
        }
        Button("Copy Title and Artist", systemImage: "doc.on.doc") { copy("\(track.title) – \(track.artist)") }
    }
    private func copy(_ text: String) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
    private func open(_ page: URL) {
        var parts = URLComponents(url: page, resolvingAgainstBaseURL: false)
        parts?.scheme = "music"
        if let url = parts?.url { NSWorkspace.shared.open(url) }
    }
}

/// Where the sound comes out, and a menu to change it.
struct OutputButton: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let outputs = model.outputs
        Menu {
            ForEach(outputs.devices) { device in
                Toggle(isOn: Binding(get: { outputs.currentID == device.id }, set: { _ in outputs.select(device) })) { Label(device.name, systemImage: device.symbol) }
            }
        } label: {
            Image(systemName: outputs.current?.symbol ?? "hifispeaker").font(.system(size: 16, weight: .medium)).frame(width: 40, height: 31).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(PressStyle()).menuIndicator(.hidden)
        .foregroundStyle(.white.opacity(0.85))
        .frame(width: 40)
        .accessibilityLabel("Sound output: \(outputs.current?.name ?? "unknown")")
        .help(outputs.current?.name ?? "Sound output")
    }
}

struct Transport: View {
    var spacing: CGFloat = 14
    var big: CGFloat = 27
    @Environment(AppModel.self) private var model
    var body: some View {
        let playing = model.nowPlaying
        HStack(spacing: spacing) {
            IconButton(symbol: "backward.fill", size: big * 0.68, width: 44, label: "Previous") { playing.previous() }
            IconButton(symbol: playing.isPlaying ? "pause.fill" : "play.fill", size: big, width: 48, dim: 1, label: playing.isPlaying ? "Pause" : "Play") { playing.playPause() }
            IconButton(symbol: "forward.fill", size: big * 0.68, width: 44, label: "Next") { playing.next() }
        }
    }
}

struct Scrubber: View {
    /// Times under the bar rather than beside it.
    var isStacked = false
    /// The song's length on the right, rather than what is left of it.
    var showsTotal = false
    @Environment(AppModel.self) private var model
    @State private var dragged: Double?
    @State private var isHovered = false

    var body: some View {
        let playing = model.nowPlaying, duration = playing.track?.duration ?? 0
        TimelineView(.periodic(from: .now, by: playing.isPlaying ? 1 : 3600)) { context in
            let length = max(duration, 1)
            let time = dragged.map { $0 * length } ?? min(max(playing.clock.position(at: context.date), 0), length)
            let left = Text(ScrubberTime.label(time)), right = Text(duration > 0 ? (isStacked || showsTotal ? ScrubberTime.label(duration) : "-" + ScrubberTime.label(length - time)) : "live")
            if isStacked {
                VStack(spacing: 4) { bar(time / length, length); HStack { left; Spacer(); right } }
            } else {
                HStack(spacing: 9) { left.frame(minWidth: 28, alignment: .trailing); bar(time / length, length); right.frame(minWidth: 32, alignment: .leading) }
            }
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.75))
        .onHover { isHovered = $0 }
        .animation(.snappy(duration: 0.2), value: isHovered)
    }

    private func bar(_ value: Double, _ length: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.2))
                Rectangle().fill(.white.opacity(0.88)).frame(width: max(3, proxy.size.width * value))
            }
            .clipShape(.capsule)
            .frame(height: isHovered || dragged != nil ? 8 : 6)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { dragged = min(max($0.location.x / proxy.size.width, 0), 1) }
                .onEnded { _ in if let dragged { model.nowPlaying.seek(to: dragged * length) }; dragged = nil })
        }
        .frame(height: 12)
        .accessibilityElement()
        .accessibilityLabel("Position")
        .accessibilityValue(ScrubberTime.label(value * length))
    }
}

enum ScrubberTime {
    static func label(_ time: TimeInterval) -> String {
        let s = Int(max(0, time))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct Hairline: View { var body: some View { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) } }

/// Another app with something loaded.
struct SessionRow: View {
    let session: PlayerSession
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 11) {
            Cover(image: model.nowPlaying.covers[session.id], side: 43, radius: 10, appID: session.track.appID)
            VStack(alignment: .leading, spacing: 1) {
                Text(session.track.title).font(.system(size: 14, weight: .semibold))
                Text(session.track.artist).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            }
            .lineLimit(1)
            Spacer(minLength: 4)
            IconButton(symbol: "text.line.first.and.arrowtriangle.forward", size: 14, width: 32, dim: 0.7, label: "Show this one") {
                withAnimation(.smooth(duration: 0.4)) { model.nowPlaying.choose(session) }
            }
            IconButton(symbol: session.clock.isPlaying ? "pause.fill" : "play.fill", size: 18, width: 34, label: session.clock.isPlaying ? "Pause" : "Play") { model.nowPlaying.playPause(session) }
            IconButton(symbol: "forward.fill", size: 16, width: 34, label: "Next") { model.nowPlaying.next(session) }
        }
        .foregroundStyle(.white)
        .padding(.leading, 17).padding(.trailing, 12).padding(.vertical, 11)
    }
}
