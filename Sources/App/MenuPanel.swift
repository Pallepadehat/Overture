import SwiftUI

/// What the menu bar item opens: the player, then the wallpaper and the things done often.
struct MenuPanel: View {
    static let window = CGSize(width: 420, height: 860)
    @Environment(AppModel.self) private var model
    @State private var tab = PlayerTab.none

    var body: some View {
        let v = model.preferences.values, shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        VStack(spacing: 0) {
            CompactPlayer(tab: $tab)
            Hairline()
            VStack(spacing: 11) {
                if let version = model.updater.availableVersion {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill")
                        Text("Overture \(version) is ready").font(.system(size: 12, weight: .semibold))
                        Spacer()
                        Button("Update") { act { model.updater.install() } }.buttonStyle(QuietButton())
                    }
                }
                HStack(spacing: 12) {
                    let wallpaper = model.library.wallpaper(model.wallpaperID(for: NSScreen.main?.uuid ?? ""))
                    WallpaperThumbnail(wallpaper: wallpaper).frame(width: 72, height: 45).clipShape(.rect(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(wallpaper.name).font(.system(size: 13, weight: .semibold))
                        Text(wallpaper.detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                    }
                    Spacer()
                    IconButton(symbol: "photo.on.rectangle.angled", size: 15, label: "Wallpaper library") { act { model.openLibrary() } }
                    IconButton(symbol: "shuffle", size: 15, label: "Another wallpaper") { model.shuffle() }
                }
                HStack(spacing: 8) {
                    action("Player", "pip") { act { model.preferences.values.floatingPlayer.toggle() } }
                    action("Preview", "rectangle.inset.filled") { act { model.lock.togglePreview() } }
                    action("Lock", "lock.fill") { act { LockSpace.lockNow() } }
                    action("Settings", "gearshape.fill") { act { model.openSettings() } }
                    action("Quit", "power") { NSApp.terminate(nil) }
                }
            }
            .padding(14)
        }
        .frame(width: CompactPlayer.width)
        .foregroundStyle(.white)
        .background { SoundGlow(scale: 0.7).frame(maxHeight: 150).frame(maxHeight: .infinity, alignment: .bottom).clipShape(shape) }
        .clipShape(shape)
        .playerGlass(shape, look: v.glass, tint: model.nowPlaying.artworkTint)
        .padding(.top, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .ignoresSafeArea()
    }

    private func act(_ work: () -> Void) { NotificationCenter.default.post(name: .closePlayers, object: nil); work() }

    private func action(_ title: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).frame(height: 17)
                Text(title).font(.system(size: 10.5, weight: .medium))
            }
            .frame(maxWidth: .infinity).padding(.vertical, 8)
            .background(.white.opacity(0.1), in: .rect(cornerRadius: 11, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
    }
}

struct WallpaperThumbnail: View {
    let wallpaper: Wallpaper
    @Environment(AppModel.self) private var model
    @State private var image: NSImage?

    var body: some View {
        Color.black.opacity(0.3)
            .overlay { if let image = image ?? model.library.cachedThumbnail(wallpaper) { Image(nsImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: wallpaper.id) { image = await model.library.thumbnail(wallpaper) }
    }
}
