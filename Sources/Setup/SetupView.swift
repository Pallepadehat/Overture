import SwiftUI

/// Three short questions: what to turn on, which wallpaper, and a few last touches.
struct SetupView: View {
    @Environment(AppModel.self) private var model
    @Environment(Setup.self) private var setup

    var body: some View {
        let wallpaper = model.library.wallpaper(model.wallpaperID(for: NSScreen.main?.uuid ?? ""))
        ZStack {
            backdrop(wallpaper)
            VStack(spacing: 0) {
                ZStack {
                    switch setup.step {
                    case .features: FeatureStep(wallpaper: wallpaper).transition(slide)
                    case .wallpaper: WallpaperStep(current: wallpaper).transition(slide)
                    case .extras: ExtrasStep().transition(slide)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                footer
            }
        }
        .foregroundStyle(.white)
        .ignoresSafeArea()
    }

    private var slide: AnyTransition {
        let way: CGFloat = setup.isGoingBack ? -1 : 1
        return .asymmetric(insertion: .offset(x: 50 * way).combined(with: .opacity), removal: .offset(x: -50 * way).combined(with: .opacity))
    }

    /// The wallpaper itself while choosing one, and only its colours the rest of the time.
    private func backdrop(_ wallpaper: Wallpaper) -> some View {
        let isChoosing = setup.step == .wallpaper
        return ZStack {
            WallpaperThumbnail(wallpaper: wallpaper).blur(radius: 60, opaque: true).overlay(.black.opacity(0.62))
            if isChoosing {
                LivePreview(wallpaper: wallpaper, isMoving: true, isSpatial: true).transition(.opacity)
                LinearGradient(stops: [.init(color: .black.opacity(0.45), location: 0), .init(color: .clear, location: 0.3), .init(color: .black.opacity(0.2), location: 0.55), .init(color: .black.opacity(0.82), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var footer: some View {
        ZStack {
            HStack(spacing: 7) {
                ForEach(setup.steps.indices, id: \.self) { i in
                    Capsule().fill(.white.opacity(i == setup.place ? 0.95 : 0.28)).frame(width: i == setup.place ? 20 : 7, height: 7)
                }
            }
            .accessibilityElement().accessibilityLabel("Step \(setup.place + 1) of \(setup.steps.count)")
            HStack {
                if setup.place > 0 {
                    Button("Back") { setup.back() }.buttonStyle(SetupButton(isMain: false)).keyboardShortcut(.cancelAction)
                }
                Spacer()
                Button(setup.isLast ? "Done" : "Continue") { setup.next() }.buttonStyle(SetupButton(isMain: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 32).padding(.bottom, 26).padding(.top, 14)
    }
}

private struct SetupButton: ButtonStyle {
    let isMain: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(isMain ? .black : .white)
            .padding(.horizontal, 20).frame(minWidth: isMain ? 108 : 0).frame(height: 36)
            .background(isMain ? AnyShapeStyle(.white) : AnyShapeStyle(.white.opacity(0.12)), in: .capsule)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .contentShape(.capsule)
    }
}

private struct Heading: View {
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 6) {
            Text(title).font(.system(size: 28, weight: .bold)).accessibilityAddTraits(.isHeader)
            Text(detail).font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.65))
        }
        .multilineTextAlignment(.center)
    }
}

// MARK: What to turn on

private struct FeatureStep: View {
    let wallpaper: Wallpaper
    @Environment(Setup.self) private var setup

    var body: some View {
        let hasAll = setup.chosen.count == Feature.allCases.count
        VStack(spacing: 0) {
            Heading(title: "What would you like?", detail: "Pick as many as you want. You can change this in Settings.")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 14) {
                ForEach(Feature.allCases) { FeatureCard(feature: $0, wallpaper: wallpaper) }
            }
            .padding(.top, 26)
            Button(hasAll ? "Turn everything off" : "Turn everything on") {
                withAnimation(.snappy(duration: 0.25)) { setup.chosen = hasAll ? [] : Set(Feature.allCases) }
            }
            .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.75))
            .padding(.top, 18)
        }
        .padding(.horizontal, 32).padding(.top, 34)
    }
}

private struct FeatureCard: View {
    let feature: Feature
    let wallpaper: Wallpaper
    @Environment(Setup.self) private var setup
    @State private var isHovered = false

    var body: some View {
        let isOn = setup.chosen.contains(feature), shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        Button {
            withAnimation(.snappy(duration: 0.25)) { if isOn { setup.chosen.remove(feature) } else { setup.chosen.insert(feature) } }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                FeaturePicture(feature: feature, wallpaper: wallpaper)
                    .frame(height: 96)
                    .clipShape(.rect(cornerRadius: 11, style: .continuous))
                    .saturation(isOn ? 1 : 0.35).opacity(isOn ? 1 : 0.7)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(feature.title).font(.system(size: 13.5, weight: .semibold))
                        Text(feature.detail).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 19)).symbolRenderingMode(.palette)
                        .foregroundStyle(isOn ? .black : .white.opacity(0.35), .white)
                        .contentTransition(.symbolEffect(.replace))
                }
                .padding(.horizontal, 5).padding(.top, 10).padding(.bottom, 4)
            }
            .padding(8)
            .background(.white.opacity(isOn ? 0.17 : isHovered ? 0.11 : 0.07), in: shape)
            .overlay { shape.strokeBorder(.white.opacity(isOn ? 0.85 : 0.1), lineWidth: isOn ? 1.5 : 1) }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityElement().accessibilityLabel("\(feature.title). \(feature.detail)").accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// A small drawing of where each thing shows up.
private struct FeaturePicture: View {
    let feature: Feature
    let wallpaper: Wallpaper

    var body: some View {
        ZStack {
            WallpaperThumbnail(wallpaper: wallpaper)
            if feature != .desktop { Color.black.opacity(0.28) }
            switch feature {
            case .desktop:
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white.opacity(0.2)).strokeBorder(.white.opacity(0.35), lineWidth: 0.7)
                    .overlay(alignment: .topLeading) { HStack(spacing: 3) { ForEach(0..<3) { _ in Circle().fill(.white.opacity(0.7)).frame(width: 4, height: 4) } }.padding(6) }
                    .frame(width: 92, height: 54).offset(x: 42, y: 20)
            case .lock:
                VStack(spacing: 9) {
                    Text("9:41").font(.system(size: 34, weight: .medium, design: .serif))
                    player(width: 86, height: 18)
                }
            case .island:
                let hangs = NotchGeometry.hasNotch
                HStack { cover(11); Spacer(); bars }
                    .padding(.horizontal, hangs ? 11 : 8).frame(width: 118, height: 19)
                    .background(.black, in: NotchShape(isFloating: !hangs, flare: 4, radius: hangs ? 8 : 10))
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, hangs ? 0 : 6)
            case .menuBar:
                HStack(spacing: 5) {
                    line(16, 0.5); line(12, 0.5); Spacer()
                    HStack(spacing: 4) { cover(10); line(34); Image(systemName: "pause.fill").font(.system(size: 7)) }
                        .padding(.horizontal, 5).frame(height: 14).background(.white.opacity(0.25), in: .rect(cornerRadius: 4))
                    line(8, 0.5); line(18, 0.5)
                }
                .padding(.horizontal, 8).frame(height: 20).background(.black.opacity(0.4)).frame(maxHeight: .infinity, alignment: .top)
            case .dock:
                HStack(spacing: 5) {
                    ForEach([0.6, 0.45, 0.35], id: \.self) { RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(.white.opacity($0)).frame(width: 18, height: 18) }
                    player(width: 82, height: 24)
                }
                .padding(5).background(.white.opacity(0.2), in: .rect(cornerRadius: 10, style: .continuous))
                .frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 7)
            case .floating:
                VStack(spacing: 5) {
                    cover(42)
                    line(34)
                    HStack(spacing: 6) { Image(systemName: "backward.fill"); Image(systemName: "pause.fill").font(.system(size: 9)); Image(systemName: "forward.fill") }.font(.system(size: 6))
                }
                .padding(7).background(.black.opacity(0.45), in: .rect(cornerRadius: 11, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    private func cover(_ side: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: side * 0.24, style: .continuous)
            .fill(LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.4), Color(red: 0.86, green: 0.2, blue: 0.42)], startPoint: .topLeading, endPoint: .bottomTrailing))
            .frame(width: side, height: side)
    }
    private func line(_ width: CGFloat, _ opacity: Double = 0.9) -> some View { Capsule().fill(.white.opacity(opacity)).frame(width: width, height: 3.5) }
    private var bars: some View {
        HStack(spacing: 1.5) { ForEach([4.0, 8, 6, 9, 5], id: \.self) { Capsule().fill(Color(red: 1, green: 0.55, blue: 0.42)).frame(width: 1.6, height: $0) } }
    }
    private func player(width: CGFloat, height: CGFloat) -> some View {
        HStack(spacing: 5) { cover(height - 7); line(width * 0.36); Spacer(minLength: 0); Image(systemName: "pause.fill").font(.system(size: 7)) }
            .padding(.horizontal, 5).frame(width: width, height: height)
            .background(.black.opacity(0.5), in: .rect(cornerRadius: height * 0.32, style: .continuous))
    }
}

// MARK: Which wallpaper

private struct WallpaperStep: View {
    let current: Wallpaper
    @Environment(AppModel.self) private var model

    /// A few from each collection, taking turns.
    private static let picks: [Wallpaper] = {
        let shelves = SceneCollection.allCases.map(\.scenes)
        return (0..<3).flatMap { i in shelves.compactMap { i < $0.count ? Wallpaper(source: .scene($0[i])) : nil } }
    }()

    var body: some View {
        VStack(spacing: 0) {
            Heading(title: "Pick a wallpaper", detail: "They’re all alive. Move the pointer to look around.").padding(.top, 34)
            Spacer()
            HStack(alignment: .firstTextBaseline) {
                Text(current.name).font(.system(size: 19, weight: .bold)).contentTransition(.opacity)
                Spacer()
                Button { model.openLibrary() } label: { Text("See all \(model.library.all.count)").padding(4).contentShape(.rect) }
                    .buttonStyle(.plain).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 32)
            ScrollView(.horizontal) {
                HStack(spacing: 12) { ForEach(Self.picks) { tile($0) } }.padding(.horizontal, 32).padding(.vertical, 10)
            }
            .scrollIndicators(.never)
        }
        .shadow(color: .black.opacity(0.35), radius: 8)
    }

    private func tile(_ wallpaper: Wallpaper) -> some View {
        let isOn = wallpaper.id == current.id, shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button { model.setWallpaper(wallpaper.id, for: nil) } label: {
            WallpaperThumbnail(wallpaper: wallpaper).frame(width: 124, height: 78).clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(isOn ? 1 : 0.18), lineWidth: isOn ? 2.5 : 1) }
                .contentShape(shape)
        }
        .buttonStyle(PressStyle()).help(wallpaper.name)
        .accessibilityLabel(wallpaper.name).accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: Last touches

private struct ExtrasStep: View {
    @Environment(AppModel.self) private var model
    @Environment(Setup.self) private var setup

    var body: some View {
        @Bindable var p = model.preferences
        let hasMusic = setup.chosen.contains(where: \.showsMusic)
        VStack(spacing: 24) {
            Heading(title: "A few last touches", detail: hasMusic ? "If macOS asks, let Overture control Music. That’s how it knows the song." : "Then you’re all set.")
            Card {
                LoginRow()
                if hasMusic {
                    Line()
                    ToggleRow(title: "Covers and lyrics", detail: "Looks up the current song online.", isOn: Binding(
                        get: { p.values.onlineArtwork && p.values.lyrics }, set: { on in var v = p.values; (v.onlineArtwork, v.lyrics, v.musicVideos) = (on, on, on); p.values = v }))
                    Line()
                    ToggleRow(title: "Move with the real sound", detail: "The glow and waveform follow the music itself. macOS asks for permission, and shows its recording dot while music plays.", isOn: $p.values.reactive)
                    Line()
                    ToggleRow(title: "Follow other apps too", detail: "Shows what plays in your browser and elsewhere, not only in Music.", isOn: $p.values.otherApps)
                }
            }
            .frame(width: 500)
        }
        .padding(.top, 20)
    }
}
