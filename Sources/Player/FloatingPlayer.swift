import SwiftUI

struct FloatingPlayerView: View {
    static let window = CGSize(width: 400, height: 780)
    /// Where the player sits inside its larger, clear window.
    static let inset: CGFloat = 26
    @Environment(AppModel.self) private var model
    @State private var page = ArtPlayer.Page.art
    @State private var tab = PlayerTab.none
    @State private var isHovered = false

    var body: some View {
        let v = model.preferences.values, isArt = v.floatingStyle == .art
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        Group {
            if isArt { ArtPlayer(page: $page) { style(.compact) }.transition(.blurReplace) }
            else { CompactPlayer(tab: $tab) { style(.art) }.transition(.blurReplace) }
        }
        .background { SoundGlow().frame(maxHeight: isArt ? 230 : 150).frame(maxHeight: .infinity, alignment: .bottom).clipShape(shape) }
        .background { if isArt, page != .art { ArtWash().transition(.opacity) } }
        .clipShape(shape)
        .playerGlass(shape, look: v.glass, tint: model.nowPlaying.artworkTint)
        .contentShape(shape)
        .gesture(WindowDragGesture())
        .overlay(alignment: .topLeading) {
            if isHovered {
                Button { model.preferences.values.floatingPlayer = false } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).frame(width: 22, height: 22).contentShape(.circle)
                }
                .buttonStyle(PressStyle()).foregroundStyle(.white)
                .glassEffect(.regular.tint(.black.opacity(0.4)), in: .circle).offset(x: -5, y: -5).transition(.opacity.combined(with: .scale(0.7))).accessibilityLabel("Close player")
            }
        }
        .background(HoverArea { isHovered = $0 }.padding(-8))
        .padding(Self.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
        .animation(.spring(duration: 0.5, bounce: 0.14), value: isArt)
        .animation(.smooth(duration: 0.45), value: page)
        .animation(.easeOut(duration: 0.18), value: isHovered)
        .onReceive(NotificationCenter.default.publisher(for: .searchMusic)) { _ in style(.compact); tab = .songs }
        #if DEBUG
        .onAppear {
            let a = CommandLine.arguments
            if a.contains("--lyrics") { page = .lyrics }
            if a.contains("--queue") { page = .queue; tab = .queue }
            if let i = a.firstIndex(of: "--search"), i + 1 < a.count { tab = .songs; model.search.text = a[i + 1] }
        }
        #endif
    }

    private func style(_ style: FloatingStyle) { model.preferences.values.floatingStyle = style }
}

extension Notification.Name { static let searchMusic = Notification.Name("overture.searchMusic") }
