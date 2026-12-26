import SwiftUI

/// A shelf with nothing on it yet: what belongs there, and how to put it there.
struct EmptyShelf: View {
    enum Kind { case yours, favorites }
    let kind: Kind
    var isBusy = false
    let action: () -> Void
    @State private var isHovered = false

    /// Pictures that suit the fan. Any three with different colours would do.
    private static let pictures: [Wallpaper] = [SceneCollection.abstract, .landscapes, .space].compactMap { $0.scenes.first.map { Wallpaper(source: .scene($0)) } }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        VStack(spacing: 0) {
            fan.padding(.bottom, 34)
            Text(kind == .yours ? "Make it yours" : "No favorites yet").font(.system(size: 24, weight: .bold))
            Text(kind == .yours ? "Drop photos and videos here, up to 8K.\nPhotos with a clear subject get depth and move with you."
                                : "Click the heart on any wallpaper and it lands here.\nYou can let the desktop change between them.")
                .font(.system(size: 13.5)).lineSpacing(3).foregroundStyle(.white.opacity(0.6)).multilineTextAlignment(.center)
                .padding(.top, 8)
            Button(action: action) {
                HStack(spacing: 7) {
                    if isBusy { ProgressView().controlSize(.small).tint(.black) } else { Image(systemName: kind == .yours ? "plus" : "square.grid.2x2").font(.system(size: 12, weight: .bold)) }
                    Text(isBusy ? "Adding…" : kind == .yours ? "Choose Files" : "Browse Wallpapers").font(.system(size: 13.5, weight: .semibold))
                }
                .foregroundStyle(.black).padding(.horizontal, 20).frame(height: 38).background(.white, in: .capsule).contentShape(.capsule)
            }
            .buttonStyle(PressStyle()).disabled(isBusy)
            .padding(.top, 24)
        }
        .frame(maxWidth: .infinity, minHeight: 500)
        .background(.white.opacity(0.03), in: shape)
        .overlay { shape.strokeBorder(.white.opacity(kind == .yours ? 0.2 : 0.07), style: kind == .yours ? .init(lineWidth: 1.5, dash: [7, 6]) : .init(lineWidth: 1)) }
        .onHover { over in withAnimation(.spring(duration: 0.45, bounce: 0.3)) { isHovered = over } }
    }

    private var fan: some View {
        ZStack {
            card(0, turn: -9, x: -86, y: 10)
            card(2, turn: 9, x: 86, y: 10)
            card(1, turn: 0, x: 0, y: -4).overlay(alignment: .bottomTrailing) {
                Image(systemName: kind == .yours ? "plus" : "heart.fill").font(.system(size: kind == .yours ? 17 : 15, weight: .bold))
                    .foregroundStyle(kind == .yours ? .black : .pink).frame(width: 40, height: 40).background(.white, in: .circle)
                    .shadow(color: .black.opacity(0.4), radius: 8, y: 3).offset(x: 12, y: 10)
            }
        }
        .frame(height: 150)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func card(_ index: Int, turn: Double, x: CGFloat, y: CGFloat) -> some View {
        if Self.pictures.indices.contains(index) {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous), spread = isHovered ? 1.14 : 1
            WallpaperThumbnail(wallpaper: Self.pictures[index]).frame(width: 188, height: 122).clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.25)) }
                .brightness(index == 1 ? 0 : -0.12)
                .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
                .rotationEffect(.degrees(turn * spread)).offset(x: x * spread, y: y)
        }
    }
}
