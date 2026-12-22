import SwiftUI

/// Proportions shared by every display. The bottom of the screen always belongs to the
/// system's login controls.
enum LockLayout {
    static let loginArea: CGFloat = 0.23

    /// How much larger than its design size everything is drawn: a 13" laptop is about 0.9, a
    /// 6K display about 1.5.
    static func scale(_ size: CGSize) -> CGFloat {
        min(max(min(size.height / 950, size.width / 1400), 0.62), 2.2)
    }

    /// Height of the digits, which are about three quarters of their font size.
    static func digits(_ size: CGSize, _ v: SettingsValues) -> CGFloat {
        168 * scale(size) * v.clockSize * 0.74 * v.clockStretch * v.clockFace.naturalStretch
    }

    /// Roughly where the date and time sit, as fractions of the screen.
    static func clockArea(_ size: CGSize, _ v: SettingsValues) -> CGRect {
        guard size.width > 0, size.height > 0 else { return .zero }
        let width = 410 * scale(size) * v.clockSize, height = 42 * scale(size) + digits(size, v)
        return CGRect(x: 0.5 - width / size.width / 2, y: 0.1, width: width / size.width, height: height / size.height)
    }
}

struct LockClockLayer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let values = model.preferences.values
        GeometryReader { proxy in
            let s = LockLayout.scale(proxy.size)
            let expanded = model.isArtShowing
            let shrink: CGFloat = expanded ? 0.7 : 1
            if values.clock {
                VStack(spacing: 12 * s * shrink) {
                    TimelineView(.everyMinute) { context in
                        Text(context.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            .font(.system(size: 25 * s * (expanded ? 0.8 : 1), weight: .semibold, design: values.clockFace == .serif ? .serif : values.clockFace == .rounded ? .rounded : .default))
                            .foregroundStyle(.white.opacity(0.92))
                            .shadow(color: .black.opacity(0.3), radius: 8 * s)
                    }
                    // Above the glass, or the digits would reflect it.
                    .zIndex(1)
                    // Drawn at its real size: scaling a view flattens the glass inside it.
                    GlassClock(face: values.clockFace, size: 168 * shrink * s * values.clockSize, stretch: values.clockStretch,
                               tint: expanded ? model.nowPlaying.artworkTint.map { Color(nsColor: $0) } : nil)
                }
                .padding(.top, proxy.size.height * (expanded ? 0.055 : 0.1))
                .frame(maxWidth: .infinity, alignment: .top)
                .animation(.smooth(duration: 0.6), value: expanded)
            }
        }
        .ignoresSafeArea()
    }
}

struct LockControlsLayer: View {
    let screenID: String
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(LockModel.self) private var state
    @Namespace private var art

    var body: some View {
        GeometryReader { proxy in
            let s = LockLayout.scale(proxy.size)
            let expanded = model.isArtShowing
            ZStack(alignment: .top) {
                if !expanded {
                    StatusRow(scale: s)
                        .padding(.top, statusTop(proxy.size, s))
                        .transition(.opacity)
                }
                if model.preferences.values.lockPlayer, model.nowPlaying.track != nil {
                    if expanded {
                        ExpandedPlayer(scale: s, size: proxy.size, art: art, screenID: screenID)
                    } else {
                        PlayerCard(scale: s, art: art, isExpanded: false)
                            .region("player", in: screenID)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .padding(.bottom, proxy.size.height * (LockLayout.loginArea + 0.05))
                    }
                }
                if state.isPreview { PreviewHint(scale: s, height: proxy.size.height * LockLayout.loginArea, close: close) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .animation(.smooth(duration: 0.6), value: expanded)
            .animation(.smooth(duration: 0.4), value: model.nowPlaying.track?.id)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    private func statusTop(_ size: CGSize, _ s: CGFloat) -> CGFloat {
        let v = model.preferences.values
        guard v.clock else { return size.height * 0.1 }
        return size.height * 0.1 + 42 * s + LockLayout.digits(size, v) + 30 * s
    }
}

/// The preview can't show macOS's own profile picture and password field, so it says where they go.
private struct PreviewHint: View {
    let scale: CGFloat
    let height: CGFloat
    let close: () -> Void

    var body: some View {
        Button(action: close) {
            VStack(spacing: 3 * scale) {
                Text("Your macOS profile and password field appear here").font(.system(size: 13 * scale, weight: .semibold))
                Text("Preview. Press Esc to close.").font(.system(size: 12 * scale)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.5), radius: 5)
        .frame(height: height)
        .frame(maxHeight: .infinity, alignment: .bottom)
    }
}

extension View {
    /// Marks this view as something to click on the lock screen.
    func region(_ name: String, in screen: String) -> some View { modifier(RegionReader(name: name, screen: screen)) }
}

private struct RegionReader: ViewModifier {
    let name: String
    let screen: String
    @Environment(LockModel.self) private var state

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { state.regions[screen, default: [:]][name] = $0 }
            .onDisappear { state.regions[screen]?[name] = nil }
    }
}

private struct StatusRow: View {
    let scale: CGFloat
    @Environment(AppModel.self) private var model

    var body: some View {
        let status = model.status, values = model.preferences.values
        HStack(spacing: 26 * scale) {
            if values.weather, let weather = status.weather {
                item(weather.symbol, weather.temperature(fahrenheit: values.fahrenheit))
            }
            if values.battery, let battery = status.battery {
                item(battery.isCharging ? "bolt.fill" : battery.symbol, "\(battery.level)%")
            }
            if values.accessories {
                ForEach(status.accessories.prefix(3)) { item($0.symbol, "\($0.level)%") }
            }
        }
        .font(.system(size: 18 * scale, weight: .semibold))
        .foregroundStyle(.white.opacity(0.88))
        .shadow(color: .black.opacity(0.35), radius: 6 * scale)
    }

    private func item(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 8 * scale) {
            Image(systemName: symbol)
            Text(text).monospacedDigit()
        }
    }
}

// MARK: - Player

private struct ExpandedPlayer: View {
    let scale: CGFloat
    let size: CGSize
    let art: Namespace.ID
    let screenID: String
    @Environment(AppModel.self) private var model
    @Environment(LockModel.self) private var state

    var body: some View {
        let s = scale
        let top = size.height * (model.preferences.values.clock ? 0.25 : 0.1)
        let room = size.height * (1 - LockLayout.loginArea) - top
        let cardHeight = 118 * s
        let cover = max(120, min(room - cardHeight - 26 * s, 400 * s))
        let showsLyrics = model.preferences.values.lyrics && hasLyricsPane

        HStack(spacing: 64 * s) {
            VStack(spacing: 24 * s) {
                CoverButton(side: cover, radius: 14 * s, art: art)
                PlayerCard(scale: s, art: art, isExpanded: true)
            }
            .region("expanded", in: screenID)
            if showsLyrics {
                LyricsPane(scale: s)
                    .frame(width: min(size.width * 0.44, 620 * s), height: room)
                    .region("lyrics", in: screenID)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: room)
        .padding(.top, top)
        .animation(.smooth(duration: 0.6), value: showsLyrics)
    }

    private var hasLyricsPane: Bool { model.nowPlaying.currentLyrics != nil }
}

/// Click it to grow the art to the whole screen, and again to put it back.
private struct CoverButton: View {
    let side: CGFloat
    let radius: CGFloat
    let art: Namespace.ID
    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    var body: some View {
        Button { model.preferences.values.lockExpanded.toggle() } label: {
            ZStack {
                if let image = model.nowPlaying.artwork {
                    Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
                } else {
                    Color.white.opacity(0.08)
                    Image(systemName: "music.note").font(.system(size: side * 0.34, weight: .medium)).foregroundStyle(.white.opacity(0.5))
                }
            }
            .frame(width: side, height: side)
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.75) }
            .shadow(color: .black.opacity(side > 100 ? 0.35 : 0), radius: side * 0.09, y: side * 0.045)
            .scaleEffect(isHovered ? 1.02 : 1)
        }
        .buttonStyle(.plain)
        .matchedGeometryEffect(id: "cover", in: art)
        .onHover { hovering in withAnimation(.snappy(duration: 0.2)) { isHovered = hovering } }
        .accessibilityLabel(model.preferences.values.lockExpanded ? "Shrink artwork" : "Show artwork full screen")
    }
}

private struct PlayerCard: View {
    let scale: CGFloat
    let art: Namespace.ID
    let isExpanded: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let s = scale, playing = model.nowPlaying
        VStack(spacing: 12 * s) {
            HStack(spacing: 14 * s) {
                if !isExpanded { CoverButton(side: 56 * s, radius: 8 * s, art: art) }
                VStack(alignment: isExpanded ? .center : .leading, spacing: 2 * s) {
                    Text(playing.track?.title ?? "").font(.system(size: 15 * s, weight: .semibold))
                    Text(playing.track?.artist ?? "").font(.system(size: 13 * s, weight: .medium)).foregroundStyle(.white.opacity(0.72))
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: isExpanded ? .center : .leading)
                if !isExpanded {
                    Waveform(isPlaying: playing.isPlaying).frame(width: 21 * s, height: 18 * s).opacity(0.85)
                }
            }
            ProgressBar(scale: s)
            HStack(spacing: 34 * s) {
                control("backward.fill", 17, "Previous") { playing.previous() }
                control(playing.isPlaying ? "pause.fill" : "play.fill", 25, playing.isPlaying ? "Pause" : "Play") { playing.playPause() }
                control("forward.fill", 17, "Next") { playing.next() }
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .trailing) {
                if isExpanded {
                    let on = model.preferences.values.lyrics
                    control(on ? "quote.bubble.fill" : "quote.bubble", 15, on ? "Hide lyrics" : "Show lyrics") {
                        model.preferences.values.lyrics.toggle()
                    }
                    .opacity(on ? 0.95 : 0.55)
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20 * s)
        .padding(.vertical, 15 * s)
        .frame(width: 350 * s)
        .background { SoundGlow(scale: 0.8).clipShape(.rect(cornerRadius: 26 * s, style: .continuous)) }
        .glassEffect(.clear.tint(.black.opacity(0.22)), in: .rect(cornerRadius: 26 * s, style: .continuous))
    }

    private func control(_ symbol: String, _ size: CGFloat, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * scale, weight: .semibold))
                .contentTransition(.symbolEffect(.replace.downUp))
                .frame(width: 40 * scale, height: 32 * scale)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.snappy(duration: 0.18), value: configuration.isPressed)
    }
}

private struct ProgressBar: View {
    let scale: CGFloat
    @Environment(AppModel.self) private var model
    @State private var dragged: Double?

    var body: some View {
        let playing = model.nowPlaying
        let duration = max(playing.track?.duration ?? 0, 1)
        // Once a second is as often as the labels change.
        TimelineView(.periodic(from: .now, by: playing.isPlaying ? 1 : 3600)) { context in
            let time = dragged.map { $0 * duration } ?? min(max(playing.clock.position(at: context.date), 0), duration)
            HStack(spacing: 8 * scale) {
                Text(Self.label(time)).frame(width: 34 * scale, alignment: .trailing)
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.22))
                        Capsule().fill(.white.opacity(0.85)).frame(width: max(5 * scale, proxy.size.width * time / duration))
                    }
                    .frame(height: (dragged == nil ? 5 : 8) * scale)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                    .gesture(DragGesture(minimumDistance: 0)
                        .onChanged { dragged = min(max($0.location.x / proxy.size.width, 0), 1) }
                        .onEnded { _ in
                            if let dragged { playing.seek(to: dragged * duration) }
                            dragged = nil
                        })
                }
                .frame(height: 14 * scale)
                Text("-" + Self.label(duration - time)).frame(width: 34 * scale, alignment: .leading)
            }
        }
        .font(.system(size: 10 * scale, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(0.7))
        .animation(.snappy(duration: 0.2), value: dragged == nil)
    }

    static func label(_ time: TimeInterval) -> String {
        let seconds = Int(max(0, time))
        return "\(seconds / 60):" + String(format: "%02d", seconds % 60)
    }
}
