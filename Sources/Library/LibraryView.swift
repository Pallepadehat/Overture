import SwiftUI
import UniformTypeIdentifiers

/// Every wallpaper there is, on shelves, under a large live view of the one in use.
struct LibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryNavigation.self) private var navigation
    @State private var isImporting = false
    @State private var isTargeted = false
    @State private var screens = NSScreen.screens
    @FocusState private var isSearching: Bool

    static let margin: CGFloat = 28

    /// Nil when one choice is for every display.
    private var target: String? { model.preferences.values.sameOnAllDisplays ? nil : navigation.display ?? screens.first?.uuid }
    private var currentID: String { model.wallpaperID(for: target ?? screens.first?.uuid ?? "") }

    var body: some View {
        let query = navigation.search.trimmingCharacters(in: .whitespaces), current = currentID
        ScrollView {
            if !query.isEmpty {
                grid("Results", model.library.matching(query), current: current) {
                    ContentUnavailableView("Nothing called “\(query)”", systemImage: "magnifyingglass", description: Text("Try a color, a place or a mood, such as stars or gradient."))
                }
            } else if navigation.filter == .all {
                front(current)
            } else {
                shelfPage(navigation.filter, current: current)
            }
        }
        .id(query.isEmpty ? navigation.filter : nil)
        // The wallpaper runs to the edge, which a permanent scroll bar would cut into.
        .scrollIndicators(.never)
        .scrollEdgeEffectStyle(.soft, for: .top)
        .ignoresSafeArea()
        .overlay(alignment: .top) { bar }
        .overlay { if isTargeted { dropHint } }
        .foregroundStyle(.white)
        .dropDestination(for: URL.self) { urls, _ in add(urls); return true } isTargeted: { isTargeted = $0 }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.image, .movie], allowsMultipleSelection: true) { if case .success(let urls) = $0 { add(urls) } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)) { _ in screens = NSScreen.screens }
        .background { Button("Search") { isSearching = true }.keyboardShortcut("f").hidden() }
    }

    private func add(_ urls: [URL]) {
        navigation.filter = .yours
        model.importFiles(urls, for: target)
    }

    // MARK: The bar

    private var bar: some View {
        @Bindable var navigation = navigation
        return HStack(spacing: 10) {
            ScrollView(.horizontal) {
                HStack(spacing: 2) {
                    ForEach(LibraryFilter.bar, id: \.self) { filter in
                        let selected = navigation.filter == filter && navigation.search.isEmpty
                        Button { navigation.search = ""; navigation.filter = filter } label: {
                            Text(filter.title).font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(selected ? 1 : 0.72))
                                .padding(.horizontal, 12).frame(height: 28)
                                .background(.white.opacity(selected ? 0.2 : 0), in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
                .padding(4)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 640)
            .clipShape(.capsule)
            .glassEffect(.regular, in: .capsule)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.6))
                TextField("Search", text: $navigation.search).textFieldStyle(.plain).font(.system(size: 12.5)).focused($isSearching)
                    .onExitCommand { navigation.search = ""; isSearching = false }
                if !navigation.search.isEmpty {
                    Button { navigation.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.6)) }.buttonStyle(.plain).accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 12).frame(width: 150, height: 36)
            .glassEffect(.regular, in: .capsule)
            Button { isImporting = true } label: {
                Group { if model.library.importing > 0 { ProgressView().controlSize(.small) } else { Image(systemName: "plus").font(.system(size: 14, weight: .semibold)) } }
                    .frame(width: 36, height: 36).contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .help("Add your own photos and videos").accessibilityLabel("Add your own photos and videos")
        }
        // Past the window's own buttons.
        .padding(.leading, 88).padding(.trailing, 14).padding(.top, 8)
        .ignoresSafeArea()
    }

    private var dropHint: some View {
        VStack(spacing: 10) {
            Image(systemName: "photo.badge.plus").font(.system(size: 40, weight: .medium))
            Text("Drop to add to your library").font(.system(size: 17, weight: .semibold))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.6))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.7), style: .init(lineWidth: 2, dash: [8, 6])).padding(12) }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    // MARK: Pages

    private func front(_ current: String) -> some View {
        let favorites = model.preferences.values.favorites.compactMap(model.library.find), yours = model.library.yours
        return LazyVStack(alignment: .leading, spacing: 30) {
            LibraryHero(wallpaper: model.library.wallpaper(current), screens: screens, target: target)
            if !favorites.isEmpty { shelf(.favorites, favorites, current) }
            if !yours.isEmpty { shelf(.yours, yours, current) }
            ForEach(SceneCollection.allCases) { collection in
                shelf(.collection(collection), collection.scenes.map { Wallpaper(source: .scene($0)) }, current)
            }
        }
        .padding(.bottom, 36)
    }

    private func shelf(_ filter: LibraryFilter, _ wallpapers: [Wallpaper], _ current: String) -> some View {
        Shelf(title: filter.title, detail: filter.detail, wallpapers: wallpapers) { navigation.filter = filter } tile: { tile($0, current) }
    }

    @ViewBuilder private func shelfPage(_ filter: LibraryFilter, current: String) -> some View {
        switch filter {
        case .favorites:
            grid(filter.title, detail: filter.detail, model.preferences.values.favorites.compactMap(model.library.find), current: current) {
                ContentUnavailableView("No favorites yet", systemImage: "heart", description: Text("Click the heart on a wallpaper to keep it here. Shuffle can stick to these."))
            }
        case .yours:
            grid(filter.title, detail: model.library.failure ?? filter.detail, model.library.yours, current: current) {
                ContentUnavailableView {
                    Label("Add your own", systemImage: "photo.badge.plus")
                } description: {
                    Text("Photos up to 8K, and videos. Drop them anywhere in this window.\nPhotos with a clear subject become spatial.")
                } actions: {
                    Button("Choose…") { isImporting = true }.buttonStyle(QuietButton())
                }
            }
        case .collection(let collection):
            grid(filter.title, detail: filter.detail, collection.scenes.map { Wallpaper(source: .scene($0)) }, current: current) { EmptyView() }
        case .all: EmptyView()
        }
    }

    private func grid(_ title: String, detail: String = "", _ wallpapers: [Wallpaper], current: String, @ViewBuilder empty: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 30, weight: .bold))
                if !detail.isEmpty { Text(detail).font(.system(size: 13)).foregroundStyle(.white.opacity(0.6)) }
            }
            if wallpapers.isEmpty {
                empty().frame(maxWidth: .infinity, minHeight: 380)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 340), spacing: 18)], spacing: 22) { ForEach(wallpapers) { tile($0, current) } }
            }
        }
        .padding(.horizontal, Self.margin).padding(.top, 76).padding(.bottom, 36)
    }

    private func tile(_ wallpaper: Wallpaper, _ current: String) -> some View {
        WallpaperTile(wallpaper: wallpaper, isCurrent: wallpaper.id == current, isFavorite: model.isFavorite(wallpaper), canMove: navigation.isInFront, screens: screens) {
            model.setWallpaper(wallpaper.id, for: target)
        }
    }
}

// MARK: - The one in use

private struct LibraryHero: View {
    let wallpaper: Wallpaper
    let screens: [NSScreen]
    let target: String?
    @Environment(AppModel.self) private var model
    @Environment(LibraryNavigation.self) private var navigation
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var p = model.preferences
        let isFavorite = model.isFavorite(wallpaper)
        ZStack(alignment: .bottomLeading) {
            LivePreview(wallpaper: wallpaper, isMoving: navigation.isInFront && !reduceMotion && !PowerState.shared.lowPower, isSpatial: p.values.spatial)
            LinearGradient(stops: [.init(color: .black.opacity(0.35), location: 0), .init(color: .clear, location: 0.25), .init(color: .clear, location: 0.45),
                                   .init(color: Color(red: 0.045, green: 0.047, blue: 0.055), location: 1)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(wallpaper.name).font(.system(size: 42, weight: .bold)).lineLimit(1).contentTransition(.opacity)
                    Text(caption).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.75))
                }
                .shadow(color: .black.opacity(0.35), radius: 12)
                HStack(spacing: 8) {
                    if !p.values.desktopEnabled {
                        Button { p.values.desktopEnabled = true } label: { pill("Show on the desktop", "display") }.buttonStyle(PressStyle())
                    }
                    Button { model.shuffle() } label: { pill("Surprise me", "shuffle") }.buttonStyle(PressStyle())
                    Button { model.toggleFavorite(wallpaper) } label: {
                        Image(systemName: isFavorite ? "heart.fill" : "heart").font(.system(size: 14, weight: .semibold)).foregroundStyle(isFavorite ? .pink : .white)
                            .contentTransition(.symbolEffect(.replace)).frame(width: 34, height: 34).contentShape(.circle).glassEffect(.regular, in: .circle)
                    }
                    .buttonStyle(PressStyle()).help(isFavorite ? "Remove from favorites" : "Add to favorites").accessibilityLabel(isFavorite ? "Remove from favorites" : "Add to favorites")
                    Menu {
                        Picker("Change by itself", selection: $p.values.shuffle) {
                            ForEach(ShuffleInterval.allCases) { Text($0 == .off ? "Never" : $0 == .quarterHour ? "Every 15 minutes" : $0 == .hour ? "Every hour" : "Every day").tag($0) }
                        }
                        .pickerStyle(.inline)
                        Toggle("Only favorites", isOn: $p.values.shuffleFavorites).disabled(p.values.favorites.count < 2)
                    } label: { pill(p.values.shuffle == .off ? "Change by itself" : "Changes \(shuffleText)", "clock.arrow.2.circlepath", hasMenu: true) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    if screens.count > 1 { displays }
                }
            }
            .padding(.horizontal, LibraryView.margin).padding(.bottom, 14)
        }
        .frame(height: 430)
        .clipped()
        .animation(.smooth(duration: 0.3), value: wallpaper.id)
    }

    private var caption: String {
        let place = target.flatMap { id in screens.first { $0.uuid == id }?.localizedName }.map { "On \($0)" } ?? (screens.count > 1 ? "On every display" : "On your desktop")
        guard model.preferences.values.desktopEnabled else { return "The desktop is off · \(wallpaper.detail)" }
        return "\(place) · \(wallpaper.detail)"
    }

    private var shuffleText: String {
        let v = model.preferences.values
        let often = switch v.shuffle { case .off: ""; case .quarterHour: "every 15 min"; case .hour: "hourly"; case .day: "daily" }
        return v.shuffleFavorites && v.favorites.count > 1 ? often + ", favorites" : often
    }

    private var displays: some View {
        @Bindable var p = model.preferences
        let choice = Binding<String?>(get: { target }, set: { id in
            if let id { navigation.display = id }
            p.values.sameOnAllDisplays = id == nil
        })
        return Menu {
            Picker("Choose for", selection: choice) {
                Text("Every display").tag(String?.none)
                ForEach(screens, id: \.uuid) { Text($0.localizedName).tag(String?.some($0.uuid)) }
            }
            .pickerStyle(.inline)
        } label: { pill(target.flatMap { id in screens.first { $0.uuid == id }?.localizedName } ?? "Every display", "display.2", hasMenu: true) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
    }

    private func pill(_ title: String, _ symbol: String, hasMenu: Bool = false) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
            Text(title).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
            if hasMenu { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.6) }
        }
        .padding(.horizontal, 14).frame(height: 34).contentShape(.capsule).glassEffect(.regular, in: .capsule)
    }
}

// MARK: - Shelves and tiles

private struct Shelf<Tile: View>: View {
    let title: String
    let detail: String
    let wallpapers: [Wallpaper]
    let showAll: () -> Void
    @ViewBuilder let tile: (Wallpaper) -> Tile
    @State private var position = ScrollPosition()
    @State private var place = Place()
    @State private var isHovered = false

    private struct Place: Equatable { var offset: CGFloat = 0; var visible: CGFloat = 0; var total: CGFloat = 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Button(action: showAll) {
                    HStack(spacing: 5) {
                        Text(title).font(.system(size: 19, weight: .bold))
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.45))
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(PressStyle()).accessibilityLabel("Show all in \(title)")
                Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
                Spacer()
                // For a mouse, which can't scroll sideways.
                HStack(spacing: 4) {
                    arrow("chevron.left", "Back", enabled: place.offset > 2) { move(-1) }
                    arrow("chevron.right", "Forward", enabled: place.offset + place.visible < place.total - 2) { move(1) }
                }
                .opacity(isHovered && place.total > place.visible ? 1 : 0)
            }
            .padding(.horizontal, LibraryView.margin)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 16) { ForEach(wallpapers) { tile($0).frame(width: 236) } }
                    .padding(.horizontal, LibraryView.margin).padding(.vertical, 5)
            }
            .scrollPosition($position)
            .scrollIndicators(.never)
            .scrollClipDisabled()
            .onScrollGeometryChange(for: Place.self) { Place(offset: $0.contentOffset.x.rounded(), visible: $0.containerSize.width, total: $0.contentSize.width) } action: { place = $1 }
        }
        .onHover { hovering in withAnimation(.easeOut(duration: 0.15)) { isHovered = hovering } }
    }

    private func move(_ way: CGFloat) {
        let step: CGFloat = 252, page = max(1, (place.visible / step).rounded(.down) - 1) * step
        withAnimation(.smooth(duration: 0.45)) { position.scrollTo(x: min(max(place.offset + way * page, 0), max(place.total - place.visible, 0))) }
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .bold)).frame(width: 26, height: 26).background(.white.opacity(0.12), in: .circle).contentShape(.circle)
        }
        .buttonStyle(PressStyle()).disabled(!enabled).opacity(enabled ? 1 : 0.35).accessibilityLabel(label)
    }
}

/// One wallpaper. Starts to move when pointed at, and a click puts it on the desktop.
private struct WallpaperTile: View {
    let wallpaper: Wallpaper
    let isCurrent: Bool
    let isFavorite: Bool
    let canMove: Bool
    let screens: [NSScreen]
    let choose: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    @State private var isPlaying = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 8) {
                WallpaperThumbnail(wallpaper: wallpaper)
                    .overlay { if isPlaying { LivePreview(wallpaper: wallpaper, isMoving: true).transition(.opacity) } }
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(.white.opacity(isCurrent ? 0.95 : isHovered ? 0.3 : 0.08), lineWidth: isCurrent ? 2.5 : 1) }
                    .shadow(color: .black.opacity(isHovered ? 0.5 : 0), radius: 14, y: 8)
                HStack(spacing: 5) {
                    Text(wallpaper.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    if isCurrent { Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).accessibilityLabel("In use") }
                    Spacer(minLength: 4)
                    if !wallpaper.isScene { Text(wallpaper.detail).font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.5)).lineLimit(1) }
                }
                .padding(.horizontal, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(wallpaper.name).accessibilityAddTraits(isCurrent ? .isSelected : [])
        .overlay(alignment: .topTrailing) { heart }
        .scaleEffect(isHovered && !reduceMotion ? 1.025 : 1)
        .animation(.smooth(duration: 0.2), value: isHovered)
        .onHover { isHovered = $0 }
        // Passing over a row of these shouldn't start every one of them.
        .task(id: isHovered && canMove) {
            guard isHovered, canMove, !reduceMotion, !PowerState.shared.lowPower, wallpaper.isScene || wallpaper.detail.hasPrefix("Live") else {
                withAnimation(.easeOut(duration: 0.2)) { isPlaying = false }
                return
            }
            try? await Task.sleep(for: .milliseconds(220))
            if !Task.isCancelled { withAnimation(.easeIn(duration: 0.25)) { isPlaying = true } }
        }
        .contextMenu { menu }
    }

    private var heart: some View {
        Button { model.toggleFavorite(wallpaper) } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart").font(.system(size: 12, weight: .bold)).foregroundStyle(isFavorite ? .pink : .white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 28, height: 28).background(.black.opacity(0.42), in: .circle).contentShape(.circle)
        }
        .buttonStyle(PressStyle())
        .padding(8)
        .opacity(isHovered || isFavorite ? 1 : 0)
        .help(isFavorite ? "Remove from favorites" : "Add to favorites")
        .accessibilityLabel(isFavorite ? "Remove \(wallpaper.name) from favorites" : "Add \(wallpaper.name) to favorites")
    }

    @ViewBuilder private var menu: some View {
        if screens.count > 1 {
            Button("Use on Every Display") { model.preferences.values.sameOnAllDisplays = true; model.setWallpaper(wallpaper.id, for: nil) }
            ForEach(screens, id: \.uuid) { screen in Button("Use on \(screen.localizedName)") { model.useWallpaper(wallpaper.id, onlyOn: screen.uuid) } }
        } else {
            Button("Use as Wallpaper", action: choose)
        }
        Button(isFavorite ? "Remove from Favorites" : "Add to Favorites") { model.toggleFavorite(wallpaper) }
        Divider()
        Button("Save 6K Still…") { export() }
        if case .file(let file) = wallpaper.source { Button("Remove from Library", role: .destructive) { model.delete(file) } }
    }

    private func export() {
        let panel = NSSavePanel(), wallpaper = wallpaper
        panel.allowedContentTypes = [.heic, .png]
        panel.nameFieldStringValue = wallpaper.name + ".heic"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task.detached {
            guard let image = await WallpaperLibrary.still(wallpaper, size: CGSize(width: 6016, height: 3384)) else { return }
            ImageLoader.write(image, to: url, type: url.pathExtension.lowercased() == "png" ? .png : .heic, quality: 0.95)
        }
    }
}
