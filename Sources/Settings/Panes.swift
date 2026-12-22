import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

struct GeneralPane: View {
    @Environment(AppModel.self) private var model
    @State private var opensAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginFailed = false

    var body: some View {
        @Bindable var p = model.preferences
        Card {
            ToggleRow(title: "Open at login", detail: loginFailed ? "macOS didn’t allow this. Move Overture to Applications and try again." : nil, isOn: Binding(get: { opensAtLogin }, set: setLogin))
            Line()
            ToggleRow(title: "Show on the desktop", detail: "Turn off to use Overture for the lock screen only.", isOn: $p.values.desktopEnabled)
        }
        Card {
            PickerRow(title: "Live motion", detail: "Moves on the lock screen, and on the desktop while no app is in front or has a window open. Always pauses in Low Power Mode.",
                      options: MotionPolicy.allCases, label: \.title, selection: $p.values.motion)
            Line()
            ToggleRow(title: "60 frames per second", detail: "Smoother scenes. 30 uses about half the energy.", isOn: $p.values.smoothMotion)
        }
        Card {
            ToggleRow(title: "Spatial depth", detail: Parallax.shared.hasLidSensor ? "Layers shift as you move the pointer or tilt your MacBook’s screen." : "Layers shift as you move the pointer.", isOn: $p.values.spatial)
            if p.values.spatial {
                Line()
                SliderRow(title: "Strength", value: $p.values.spatialStrength, range: 0.2...1)
            }
        }
        Card {
            ToggleRow(title: "Match the macOS wallpaper", detail: "Also sets a full-resolution still as your system wallpaper. Overture’s lock screen already does this while it’s on. Your old picture returns when you turn this off or quit. macOS can’t restore an Aerial, so you’d pick that again yourself.", isOn: $p.values.matchSystemWallpaper)
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            loginFailed = false
        } catch { loginFailed = true }
        opensAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct WallpapersPane: View {
    @Environment(AppModel.self) private var model
    @State private var display: String?
    @State private var isImporting = false
    @State private var isTargeted = false
    @State private var screens = NSScreen.screens

    var body: some View {
        @Bindable var p = model.preferences
        let target = p.values.sameOnAllDisplays ? nil : (display ?? screens.first?.uuid)

        if screens.count > 1 {
            Card {
                ToggleRow(title: "Same on every display", isOn: $p.values.sameOnAllDisplays)
                if !p.values.sameOnAllDisplays {
                    Line()
                    HStack(spacing: 10) { ForEach(screens, id: \.uuid) { screenButton($0, selected: $0.uuid == target) } }.padding(14)
                }
            }
        }
        Card {
            PickerRow(title: "Shuffle", options: ShuffleInterval.allCases, label: \.title, selection: $p.values.shuffle)
        }
        Card {
            Row(title: "Add your own", detail: model.library.failure ?? "Photos up to 8K, and videos. Drop them here. Photos with a clear subject become spatial.") {
                if model.library.importing > 0 { ProgressView().controlSize(.small) }
                Button("Choose…") { isImporting = true }.buttonStyle(QuietButton())
            }
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 210), spacing: 14)], spacing: 16) {
            ForEach(model.library.all) { wallpaper in
                tile(wallpaper, selected: model.wallpaperID(for: target ?? screens.first?.uuid ?? "") == wallpaper.id) {
                    model.setWallpaper(wallpaper.id, for: target)
                }
            }
        }
        .padding(.top, 4)
        .overlay { if isTargeted { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.7), lineWidth: 2) } }
        .dropDestination(for: URL.self) { urls, _ in model.importFiles(urls, for: target); return true } isTargeted: { isTargeted = $0 }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.importFiles(urls, for: target) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
    }

    private func screenButton(_ screen: NSScreen, selected: Bool) -> some View {
        Button { display = screen.uuid } label: {
            VStack(spacing: 6) {
                WallpaperThumbnail(wallpaper: model.library.wallpaper(model.wallpaperID(for: screen.uuid)))
                    .aspectRatio(screen.frame.width / screen.frame.height, contentMode: .fit)
                    .frame(height: 62)
                    .clipShape(.rect(cornerRadius: 6, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(selected ? 0.95 : 0.15), lineWidth: selected ? 2 : 1) }
                Text(screen.localizedName).font(.system(size: 11, weight: .medium)).lineLimit(1)
                Text("\(Int(screen.pixelSize.width)) × \(Int(screen.pixelSize.height))").font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.5))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func tile(_ wallpaper: Wallpaper, selected: Bool, choose: @escaping () -> Void) -> some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 7) {
                WallpaperThumbnail(wallpaper: wallpaper)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 11, style: .continuous))
                    .overlay { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(selected ? 0.95 : 0.1), lineWidth: selected ? 2.5 : 1) }
                HStack(alignment: .firstTextBaseline) {
                    Text(wallpaper.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    Text(wallpaper.detail).font(.system(size: 10)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                }
                .padding(.horizontal, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button("Save 6K Still…") { export(wallpaper) }
            if case .file(let file) = wallpaper.source { Button("Remove from Overture", role: .destructive) { model.delete(file) } }
        }
    }

    private func export(_ wallpaper: Wallpaper) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.heic, .png]
        panel.nameFieldStringValue = wallpaper.name + ".heic"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task.detached {
            guard let image = await WallpaperLibrary.still(wallpaper, size: CGSize(width: 6016, height: 3384)) else { return }
            ImageLoader.write(image, to: url, type: url.pathExtension.lowercased() == "png" ? .png : .heic, quality: 0.95)
        }
    }
}

struct PlayersPane: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var p = model.preferences
        let v = p.values
        Card {
            ToggleRow(title: "Dynamic Island", detail: "Lives in the notch. Point at it to open the player.", isOn: $p.values.island)
            if v.island {
                Line()
                ToggleRow(title: "On every display", detail: "Also draws one on displays without a notch.", isOn: $p.values.islandOnAllDisplays)
                Line()
                ToggleRow(title: "Announce new songs", isOn: $p.values.islandPeek)
            }
        }
        Card {
            ToggleRow(title: "Dock player", detail: "Sits on the Dock, wherever yours is. Click it for the queue.", isOn: $p.values.dockPlayer)
            Line()
            ToggleRow(title: "Song in the menu bar", isOn: $p.values.menuBarPlayer)
        }
        Card {
            ToggleRow(title: "Floating player", detail: "Drag it anywhere. Click the cover to change its size.", isOn: $p.values.floatingPlayer)
            Line()
            PickerRow(title: "Size", options: FloatingStyle.allCases, label: \.title, selection: $p.values.floatingStyle)
        }
        Card {
            Row(title: "Search from anywhere", detail: "Opens the floating player, ready to type.") {
                Picker("Shortcut", selection: $p.values.hotKey) { ForEach(HotKeyChoice.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
            }
            Line()
            ToggleRow(title: "Search all of Apple Music", detail: "Your own library plays right away. Other songs open in your music app.", isOn: $p.values.searchAppleMusic)
        }
        Card {
            PickerRow(title: "Glass", options: GlassLook.allCases, label: \.title, selection: $p.values.glass)
            Line()
            ToggleRow(title: "Sound glow", detail: "Light in the cover’s colour, also on the lock screen.", isOn: $p.values.glow)
            if v.glow { Line(); SliderRow(title: "Glow strength", value: $p.values.glowStrength, range: 0.3...1.2) }
            Line()
            ToggleRow(title: "Move with the real sound", detail: "Listens to your music player only, and only while it plays. macOS shows its recording dot meanwhile. When off, the glow moves gently on its own.", isOn: $p.values.reactive)
        }
        if v.reactive, model.equalizer.state == .needsPermission { AudioPermissionCard() }
    }
}

struct AudioPermissionCard: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        Card {
            Row(title: "Permission needed", detail: "Allow Overture under Screen & System Audio Recording. Your music plays normally until then.") {
                Button("Open Settings") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")!) }.buttonStyle(QuietButton())
                Button("Try Again") { model.equalizer.retry() }.buttonStyle(QuietButton())
            }
        }
    }
}

struct MediaPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var p = model.preferences
        Card { ToggleRow(title: "Media player", isOn: $p.values.mediaEnabled) }
        if p.values.mediaEnabled {
            Card {
                Text("Source").font(.system(size: 13, weight: .semibold)).padding([.horizontal, .top], 14)
                HStack(spacing: 0) {
                    source(.auto, "Auto") { Image(systemName: "person.2.wave.2.fill").font(.system(size: 21)) }
                    source(.spotify, "Spotify") { appIcon(.spotify) }
                    source(.music, "Music") { appIcon(.music) }
                }
                .padding(.vertical, 10)
                .glassEffect(.clear.tint(.black.opacity(0.25)), in: .rect(cornerRadius: 16, style: .continuous))
                .padding(14)
            }
            Note("Auto shows whichever app is playing. Pick Spotify or Music to only ever show that app.")
            if p.values.source == .auto {
                Card { ToggleRow(title: "Other apps too", detail: "Videos and music in browsers and elsewhere. Controlling them needs Accessibility, which macOS asks for the first time.", isOn: $p.values.otherApps) }
            }
            ForEach(Player.scriptable.filter { model.nowPlaying.access[$0] == .denied }, id: \.self) { player in
                Card {
                    Row(title: "\(player.name) is blocked", detail: "Allow Overture under Automation in Privacy & Security, then come back.") {
                        Button("Open Settings") { openPrivacy("Automation") }.buttonStyle(QuietButton())
                    }
                }
            }
            Card {
                ToggleRow(title: "Music videos", detail: "Plays Apple’s clip of the video behind the lock screen, or the album’s animated cover. Without either, the cover art fills the screen.", isOn: $p.values.musicVideos)
                Line()
                Row(title: "Your own videos", detail: "Name files “Artist - Title.mp4” and they play full length, in time with the song.") {
                    Button("Show Folder") { showFolder() }.buttonStyle(QuietButton())
                }
                Line()
                ToggleRow(title: "Full-size artwork", detail: "Looks up a sharper cover than your player provides.", isOn: $p.values.onlineArtwork)
                Line()
                ToggleRow(title: "Show on the desktop too", detail: "While music plays, its art or video replaces your wallpaper.", isOn: $p.values.artOnDesktop)
            }
            Card { ToggleRow(title: "EQ", detail: eqDetail, isOn: $p.values.equalizer) }
            if p.values.equalizer {
                if model.equalizer.state == .needsPermission {
                    AudioPermissionCard()
                }
                Card {
                    HStack(spacing: 0) {
                        ForEach(EqualizerFilter.bands.indices, id: \.self) { i in
                            BandSlider(name: EqualizerFilter.bands[i].name, gain: $p.values.equalizerGains[i])
                        }
                    }
                    .padding(.vertical, 14)
                }
                Button { p.values.equalizerGains = [0, 0, 0, 0, 0] } label: {
                    Card { Text("Reset EQ").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(red: 0.5, green: 0.72, blue: 1)).frame(maxWidth: .infinity).padding(.vertical, 11) }
                }
                .buttonStyle(.plain)
                .disabled(p.values.equalizerGains.allSatisfy { $0 == 0 })
                Note("Shapes only your music player. Other apps are never touched.")
            }
        }
    }

    private var eqDetail: String? {
        switch model.equalizer.state {
        case .off, .needsPermission: nil
        case .waiting: "Starts with your next song."
        case .running: "On for \(model.nowPlaying.track?.player.name ?? "your player")."
        case .failed(let reason): "Couldn’t start (\(reason)). Your music plays normally."
        }
    }

    private func source(_ value: PlayerSource, _ name: String, @ViewBuilder icon: () -> some View) -> some View {
        let selected = model.preferences.values.source == value
        return Button { model.preferences.values.source = value } label: {
            VStack(spacing: 8) {
                Text(name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(selected ? 1 : 0.6))
                icon().frame(width: 34, height: 34).opacity(selected ? 1 : 0.7)
                Circle().fill(.white.opacity(selected ? 1 : 0)).frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private func appIcon(_ player: Player) -> some View {
        if let url = player.appURL {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
        } else {
            Image(systemName: "arrow.down.app").font(.system(size: 21)).foregroundStyle(.white.opacity(0.6)).help("\(player.name) isn’t installed")
        }
    }

    private func openPrivacy(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_\(pane)")!)
    }

    private func showFolder() {
        try? FileManager.default.createDirectory(at: Folders.videos, withIntermediateDirectories: true)
        NSWorkspace.shared.open(Folders.videos)
    }
}

struct LockPane: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var p = model.preferences
        Card {
            ToggleRow(title: "Use Overture’s lock screen", detail: LockSpace.shared == nil ? "This version of macOS doesn’t allow it." : "Fills the whole screen, with your profile picture and password field on top. Overture becomes your macOS wallpaper while it runs, and yours returns when you quit.", isOn: $p.values.lockEnabled)
            Line()
            Row(title: "See how it looks") { Button("Preview") { model.lock.togglePreview() }.buttonStyle(QuietButton()) }
        }
        Card {
            ToggleRow(title: "Music player", isOn: $p.values.lockPlayer)
            Line()
            ToggleRow(title: "Full-screen art", detail: "The song’s video or cover fills the screen. Clicking the cover on the lock screen switches this too.", isOn: $p.values.lockExpanded)
            Line()
            ToggleRow(title: "Lyrics", detail: "Light up word by word beside the art.", isOn: $p.values.lyrics)
            if p.values.lyrics, let track = model.nowPlaying.track {
                Line()
                Row(title: "Lyrics timing", detail: timing(track)) {
                    Text(String(format: "%+.1f s", model.nowPlaying.lyricsOffset)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                    Stepper("Lyrics timing", value: Binding(get: { model.nowPlaying.lyricsOffset }, set: { model.nowPlaying.lyricsOffset = $0 }), in: -5...5, step: 0.1).labelsHidden()
                }
            }
        }
        Card { ToggleRow(title: "Subject in front of the clock", detail: "For photos with a clear subject.", isOn: $p.values.subjectInFront) }
    }

    private func timing(_ track: Track) -> String {
        switch model.nowPlaying.lyrics {
        case .loaded(let l): l.timing == .word ? "“\(track.title)” has real word timings." : "“\(track.title)” is timed by line, so words are estimated."
        case .loading: "Looking for “\(track.title)”…"
        case .notFound: "No synced lyrics for “\(track.title)”."
        case .failed: "Couldn’t reach LRCLIB."
        case .none: ""
        }
    }
}

struct ClockPane: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var p = model.preferences
        let v = p.values
        ZStack {
            WallpaperThumbnail(wallpaper: model.library.wallpaper(model.wallpaperID(for: NSScreen.main?.uuid ?? "")))
            GlassClock(face: v.clockFace, size: 76 * v.clockSize, stretch: v.clockStretch).opacity(v.clock ? 1 : 0)
        }
        .frame(height: 210)
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        Card {
            ToggleRow(title: "Glass clock", isOn: $p.values.clock)
            if v.clock {
                Line()
                PickerRow(title: "Typeface", options: ClockFace.allCases, label: \.title, selection: $p.values.clockFace)
                Line()
                SliderRow(title: "Size", value: $p.values.clockSize, range: 0.7...1.4)
                Line()
                SliderRow(title: "Stretch", value: $p.values.clockStretch, range: 0.8...1.9)
            }
        }
    }
}

struct BatteryPane: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var p = model.preferences
        Card { ToggleRow(title: "Show battery", detail: model.status.battery.map { "\($0.level)% \($0.isCharging ? "on power" : "on battery")" } ?? "This Mac has no battery.", isOn: $p.values.battery) }
            .onAppear { model.status.refresh() }
    }
}

struct AccessoriesPane: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        @Bindable var p = model.preferences
        Card {
            ToggleRow(title: "Show accessories", detail: "Battery levels of connected headphones, mice and keyboards.", isOn: $p.values.accessories)
            ForEach(model.status.accessories) { item in
                Line()
                Row(title: item.name) { Label("\(item.level)%", systemImage: item.symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.75)) }
            }
        }
        .onAppear { model.status.refresh() }
        if model.status.accessories.isEmpty { Note("Nothing connected is reporting a battery level.") }
    }
}

struct WeatherPane: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var results: [Place] = []
    @State private var message: String?

    var body: some View {
        @Bindable var p = model.preferences
        Card {
            ToggleRow(title: "Show weather", detail: p.values.weather && p.values.place == nil ? "Choose a town below." : nil, isOn: $p.values.weather)
            if p.values.weather {
                Line()
                Row(title: p.values.place?.name ?? "Town") {
                    if let w = model.status.weather { Label(w.temperature(fahrenheit: p.values.fahrenheit), systemImage: w.symbol).font(.system(size: 12, weight: .medium)) }
                    TextField("Search for a town", text: $query).textFieldStyle(.roundedBorder).frame(width: 180).onSubmit(search)
                }
                ForEach(results, id: \.self) { place in
                    Line()
                    Row(title: place.name) { Button("Use") { p.values.place = place; results = []; query = "" }.buttonStyle(QuietButton()) }
                }
                Line()
                ToggleRow(title: "Fahrenheit", isOn: $p.values.fahrenheit)
            }
        }
        Note(message ?? "From Open-Meteo. Only the town’s rough position is sent, never your location.")
    }

    private func search() {
        guard !query.isEmpty else { return }
        Task {
            do {
                results = try await Status.places(named: query)
                message = results.isEmpty ? "No town called “\(query)”." : nil
            } catch { message = "Couldn’t search. Check your connection." }
        }
    }
}

struct AboutPane: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var updater = model.updater
        Card {
            Row(title: "Overture \(updater.currentVersion)", detail: status) {
                switch updater.check {
                case .checking: ProgressView().controlSize(.small)
                case .available: Button("Install…") { updater.install() }.buttonStyle(QuietButton())
                default: Button("Check for updates") { updater.checkNow() }.buttonStyle(QuietButton()).disabled(!updater.canCheck)
                }
            }
            Line()
            ToggleRow(title: "Check for updates automatically", detail: "Once a day. A new version shows up in the menu bar panel.", isOn: $updater.checksAutomatically)
            Line()
            ToggleRow(title: "Install updates automatically", isOn: $updater.downloadsAutomatically).disabled(!updater.checksAutomatically)
        }
        Card {
            VStack(alignment: .leading, spacing: 8) {
            Text("What leaves your Mac").font(.system(size: 13, weight: .semibold))
            Text("Song titles and artists go to LRCLIB for lyrics and to Apple for covers and videos. What you type in search goes to Apple too, unless you turn off Search all of Apple Music. The weather town goes to Open-Meteo. Update checks read one file from GitHub. There are no accounts and no analytics. Turn off Lyrics, Music videos and Full-size artwork, and nothing about your music is sent.")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineSpacing(2)
            }
            .padding(14)
        }
    }

    private var status: String {
        switch model.updater.check {
        case .idle: model.updater.lastCheck.map { "Last checked \($0.formatted(.relative(presentation: .named)))" } ?? "Not checked yet"
        case .checking: "Checking…"
        case .upToDate: "This is the latest version."
        case .available(let version): "Version \(version) is available."
        case .failed(let message): message
        }
    }
}
