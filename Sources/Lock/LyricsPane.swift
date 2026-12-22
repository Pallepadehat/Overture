import SwiftUI

/// The song's lines, the current one lighting up word by word.
///
/// Only the current line redraws every frame. The rest stays still until the song moves on,
/// which the pane sleeps until.
struct LyricsPane: View {
    let scale: CGFloat
    @Environment(AppModel.self) private var model
    @State private var current: Int?

    var body: some View {
        let playing = model.nowPlaying
        if let lyrics = playing.currentLyrics {
            ScrollViewReader { reader in
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20 * scale) {
                        Color.clear.frame(height: 130 * scale)
                        ForEach(lyrics.lines) { line in
                            row(line, distance: abs(line.id - (current ?? -1)))
                                .id(line.id)
                                .contentShape(.rect)
                                .onTapGesture { playing.seek(to: line.start) }
                        }
                        Color.clear.frame(height: 260 * scale)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 12 * scale)
                }
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                                           .init(color: .black, location: 0.72), .init(color: .clear, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .onChange(of: current) { _, line in
                    withAnimation(.spring(duration: 0.7, bounce: 0.12)) { reader.scrollTo(line ?? 0, anchor: UnitPoint(x: 0, y: 0.32)) }
                }
                .task(id: Key(clock: playing.clock, offset: playing.lyricsOffset, count: lyrics.lines.count, first: lyrics.lines.first)) {
                    current = lyrics.lineIndex(at: time(.now))
                    reader.scrollTo(current ?? 0, anchor: UnitPoint(x: 0, y: 0.32))
                    await follow(lyrics)
                }
            }
        }
    }

    private struct Key: Hashable {
        var clock: PlaybackClock
        var offset: TimeInterval
        var count: Int
        var first: LyricLine?
        static func == (a: Key, b: Key) -> Bool { a.clock == b.clock && a.offset == b.offset && a.count == b.count && a.first == b.first }
        func hash(into hasher: inout Hasher) { hasher.combine(offset); hasher.combine(count); hasher.combine(clock.timestamp) }
    }

    private func time(_ date: Date) -> TimeInterval { model.nowPlaying.clock.position(at: date) + model.nowPlaying.lyricsOffset }

    private func follow(_ lyrics: Lyrics) async {
        guard model.nowPlaying.clock.isPlaying else { return }
        while !Task.isCancelled {
            let now = time(.now)
            let index = lyrics.lineIndex(at: now)
            if index != current { current = index }
            guard let next = lyrics.lines.first(where: { $0.start > now }) else { return }
            try? await Task.sleep(for: .seconds(max(0.01, next.start - now)))
        }
    }

    @ViewBuilder
    private func row(_ line: LyricLine, distance: Int) -> some View {
        let size = 33 * scale
        let font = Font.system(size: size, weight: .bold)
        Group {
            if line.id == current {
                TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !model.nowPlaying.isPlaying)) { context in
                    let now = time(context.date)
                    FlowLayout(spacing: size * 0.26, lineSpacing: size * 0.1) {
                        ForEach(Array(line.words.enumerated()), id: \.offset) { _, word in
                            KaraokeWord(word: word, time: now, font: font, fontSize: size, dimOpacity: 0.36)
                        }
                    }
                }
            } else {
                // Same layout as the lit line, so nothing shifts when it becomes current.
                FlowLayout(spacing: size * 0.26, lineSpacing: size * 0.1) {
                    ForEach(Array(line.words.enumerated()), id: \.offset) { _, word in Text(word.text).font(font) }
                }
                .foregroundStyle(.white)
                .opacity(max(0.16, 0.4 - Double(distance) * 0.05))
            }
        }
        .shadow(color: .black.opacity(0.22), radius: 10 * scale)
        .animation(.smooth(duration: 0.5), value: distance)
    }
}
