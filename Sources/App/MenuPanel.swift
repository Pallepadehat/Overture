import SwiftUI

/// The menu bar panel: what is on screen, what is playing, and the few things done often.
struct MenuPanel: View {
    let openSettings: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private var screenID: String { NSScreen.main?.uuid ?? "" }

    var body: some View {
        let wallpaper = model.library.wallpaper(model.wallpaperID(for: screenID))
        VStack(spacing: 12) {
            WallpaperThumbnail(wallpaper: wallpaper)
                .frame(height: 158)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(wallpaper.name).font(.headline)
                        Text(wallpaper.detail).font(.caption).opacity(0.8)
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 5)
                    .padding(12)
                }

            HStack(spacing: 8) {
                action("Shuffle", "shuffle") { model.shuffle() }
                action("Preview", "rectangle.inset.filled") { dismiss(); model.lock.togglePreview() }
                action("Lock", "lock.fill") { dismiss(); LockSpace.lockNow() }
            }

            if let track = model.nowPlaying.track {
                HStack(spacing: 10) {
                    Group {
                        if let image = model.nowPlaying.artwork { Image(nsImage: image).resizable().scaledToFill() }
                        else { Color.primary.opacity(0.1).overlay { Image(systemName: "music.note").foregroundStyle(.secondary) } }
                    }
                    .frame(width: 38, height: 38)
                    .clipShape(.rect(cornerRadius: 6, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(track.title).fontWeight(.medium)
                        Text(track.artist).font(.callout).foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 4)
                    Button { model.nowPlaying.playPause() } label: {
                        Image(systemName: model.nowPlaying.isPlaying ? "pause.fill" : "play.fill").font(.title3).frame(width: 28, height: 28).contentShape(.rect)
                    }
                    .accessibilityLabel(model.nowPlaying.isPlaying ? "Pause" : "Play")
                    Button { model.nowPlaying.next() } label: { Image(systemName: "forward.fill").frame(width: 28, height: 28).contentShape(.rect) }
                        .accessibilityLabel("Next")
                }
                .buttonStyle(PressStyle())
            }

            Divider()
            HStack {
                Button("Settings…") { dismiss(); openSettings() }.keyboardShortcut(",")
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }.keyboardShortcut("q")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 292)
    }

    private func action(_ title: String, _ symbol: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(title).font(.caption)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: 10, style: .continuous))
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
            .overlay { if let image { Image(nsImage: image).resizable().scaledToFill() } }
            .clipped()
            .task(id: wallpaper.id) { image = await model.library.thumbnail(wallpaper) }
    }
}
