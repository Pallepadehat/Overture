import AppKit
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, players, media, lock, clock, battery, accessories, weather, about
    var id: Self { self }

    var title: String {
        switch self {
        case .lock: "Lock Screen"
        default: rawValue.capitalized
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .players: "pip.fill"
        case .media: "play.fill"
        case .lock: "lock.fill"
        case .clock: "clock.fill"
        case .battery: "bolt.fill"
        case .accessories: "headphones"
        case .weather: "cloud.fill"
        case .about: "info"
        }
    }

    /// Extra words the sidebar's search should find this section by.
    var keywords: String {
        switch self {
        case .general: "login start motion live battery frame rate performance spatial parallax tilt"
        case .players: "island notch dock menu bar floating glow waveform search shortcut hotkey glass"
        case .media: "apple music browser equalizer eq music video artwork desktop"
        case .lock: "lyrics player art subject depth"
        case .clock: "time font stretch size glass"
        case .battery: "power charge"
        case .accessories: "airpods bluetooth mouse keyboard"
        case .weather: "temperature town city"
        case .about: "privacy version update updates sparkle"
        }
    }

    static let main: [SettingsSection] = [.general, .players, .media, .lock]
    static let overlays: [SettingsSection] = [.clock, .weather, .battery, .accessories]
}

@MainActor @Observable
final class SettingsNavigation { var section = SettingsSection.general }

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let model: AppModel
    private let navigation = SettingsNavigation()
    private var window: NSWindow?

    init(model: AppModel) { self.model = model }

    func show(_ section: SettingsSection? = nil) {
        if let section { navigation.section = section }
        let window = window ?? make()
        self.window = window
        AppWindows.present(window)
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 640),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Overture"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentMinSize = CGSize(width: 660, height: 480)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Settings")

        let blur = NSVisualEffectView()
        blur.material = .hudWindow
        blur.blendingMode = .behindWindow
        blur.state = .active
        let host = NSHostingView(rootView: SettingsView().environment(model).environment(navigation).environment(\.colorScheme, .dark))
        host.sizingOptions = []
        host.frame = blur.bounds
        host.autoresizingMask = [.width, .height]
        blur.addSubview(host)
        window.contentView = blur
        return window
    }

    func windowWillClose(_ notification: Notification) { AppWindows.closing(notification) }
}

struct SettingsView: View {
    @Environment(SettingsNavigation.self) private var navigation
    @Environment(AppModel.self) private var model
    @State private var search = ""

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 188)
            Rectangle().fill(.white.opacity(0.07)).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Label(navigation.section.title, systemImage: navigation.section.symbol)
                        .font(.system(size: 22, weight: .bold))
                        .padding(.bottom, 8)
                    pane
                }
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 24)
                .padding(.top, 44)
                .padding(.bottom, 28)
            }
            .id(navigation.section)
            .scrollIndicators(.never)
            .scrollEdgeEffectStyle(.soft, for: .top)
        }
        .background(Color(red: 0.05, green: 0.08, blue: 0.11).opacity(0.42))
        .ignoresSafeArea()
        .foregroundStyle(.white)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.5))
                TextField("Search", text: $search).textFieldStyle(.plain).onSubmit {
                    if let first = matches(SettingsSection.allCases).first { navigation.section = first } else if showsLibrary { model.openLibrary() }
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(.white.opacity(0.09), in: .rect(cornerRadius: 9, style: .continuous))
            .padding(.bottom, 10)

            if showsLibrary { libraryButton }
            rows(SettingsSection.main)
            if !matches(SettingsSection.overlays).isEmpty {
                Text("On the lock screen").font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.45))
                    .padding(.leading, 8).padding(.top, 16).padding(.bottom, 5)
                rows(SettingsSection.overlays)
            }
            Spacer(minLength: 12)
            rows([.about])
        }
        .padding(.horizontal, 12)
        .padding(.top, 48)
        .padding(.bottom, 14)
    }

    private var showsLibrary: Bool {
        let text = search.trimmingCharacters(in: .whitespaces).lowercased()
        return text.isEmpty || "wallpaper library image photo video 6k import display monitor shuffle favorites".contains(text)
    }

    /// Wallpapers have a window of their own.
    private var libraryButton: some View {
        Button { model.openLibrary() } label: {
            HStack(spacing: 8) {
                WallpaperThumbnail(wallpaper: model.library.wallpaper(model.wallpaperID(for: NSScreen.main?.uuid ?? "")))
                    .frame(width: 34, height: 26).clipShape(.rect(cornerRadius: 6, style: .continuous))
                Text("Wallpapers").font(.system(size: 13, weight: .semibold)).lineLimit(1).fixedSize()
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.forward").font(.system(size: 9, weight: .bold)).foregroundStyle(.white.opacity(0.45))
            }
            .padding(6).padding(.trailing, 4)
            .background(.white.opacity(0.08), in: .rect(cornerRadius: 10, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .padding(.bottom, 8)
        .help("Open the wallpaper library")
    }

    private func matches(_ sections: [SettingsSection]) -> [SettingsSection] {
        let text = search.trimmingCharacters(in: .whitespaces).lowercased()
        return text.isEmpty ? sections : sections.filter { ($0.title.lowercased() + " " + $0.keywords).contains(text) }
    }

    private func rows(_ sections: [SettingsSection]) -> some View {
        ForEach(matches(sections)) { section in
            let selected = navigation.section == section
            Button { navigation.section = section } label: {
                HStack(spacing: 10) {
                    Image(systemName: section.symbol)
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(.white.opacity(selected ? 0.16 : 0.08), in: .rect(cornerRadius: 7, style: .continuous))
                        .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(.white.opacity(0.09)) }
                    Text(section.title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 0)
                }
                .padding(4)
                .background(.white.opacity(selected ? 0.15 : 0), in: .rect(cornerRadius: 10, style: .continuous))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
    }

    @ViewBuilder private var pane: some View {
        switch navigation.section {
        case .general: GeneralPane()
        case .players: PlayersPane()
        case .media: MediaPane()
        case .lock: LockPane()
        case .clock: ClockPane()
        case .battery: BatteryPane()
        case .accessories: AccessoriesPane()
        case .weather: WeatherPane()
        case .about: AboutPane()
        }
    }
}
