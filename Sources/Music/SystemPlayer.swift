import AppKit

/// Follows what macOS says is playing: a video in a browser, or for Apple Music, exactly which
/// song it is and where its cover lives.
///
/// macOS only tells its own programs what is playing, so this keeps one small `osascript`
/// running that watches and prints a line whenever something changes.
@MainActor
final class SystemPlayer {
    private(set) var session: PlayerSession?
    var onChange: (() -> Void)?
    private var process: Process?
    private var buffer = Data()

    func start() {
        guard process == nil else { return }
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", Self.script]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        process.terminationHandler = { [weak self] ended in Task { @MainActor in if self?.process === ended { self?.process = nil } } }
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            Task { @MainActor in self?.receive(data) }
        }
        do { try process.run(); self.process = process } catch { log.error("System player: \(error)") }
    }

    func stop() {
        process?.terminate()
        process = nil
        buffer.removeAll()
        if session != nil { session = nil; onChange?() }
    }

    private func receive(_ data: Data) {
        guard process != nil else { return }
        buffer.append(data)
        while let end = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<end]
            session = Self.session(from: Data(line))
            buffer = Data(buffer[buffer.index(after: end)...])
            onChange?()
        }
    }

    nonisolated static func session(from line: Data) -> PlayerSession? {
        struct Info: Decodable { var app: String?; var playing: Bool?; var title: String?; var artist: String?; var album: String?; var duration: Double?; var elapsed: Double?; var at: Double?; var art: String?
            var artURL: String?; var song: Int?; var album_: Int?; var artist_: Int?; var explicit: Bool?; var station: String? }
        guard let info = try? JSONDecoder().decode(Info.self, from: line), let app = info.app, let title = info.title, !title.isEmpty else { return nil }
        var artwork: URL?
        if let remote = info.artURL.flatMap(URL.init(string:)), remote.scheme == "https" {
            artwork = remote
        } else if let text = info.art, let data = Data(base64Encoded: text) {
            let file = DiskCache.file(for: URL(string: "art://\(text.count)-\(text.suffix(40).filter(\.isLetter))")!, ext: "img")
            if FileManager.default.fileExists(atPath: file.path) || (try? data.write(to: file)) != nil { artwork = file }
        }
        let at = (info.at ?? 0) > 0 ? Date(timeIntervalSince1970: info.at!) : .now
        return PlayerSession(
            track: Track(id: app + title, title: title, artist: info.artist ?? "", album: info.album ?? "", duration: info.duration ?? 0, player: .other, artworkURL: artwork,
                         store: info.song == nil && info.album_ == nil && info.station == nil ? nil : StoreInfo(song: info.song, album: info.album_, artist: info.artist_, isExplicit: info.explicit ?? false, station: info.station),
                         otherApp: app),
            clock: PlaybackClock(position: info.elapsed ?? 0, timestamp: at, isPlaying: info.playing ?? false)
        )
    }

    private static let script = """
    ObjC.import('Foundation');
    function run() {
      $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
      ObjC.bindFunction('getppid', ['int', []]);
      const R = $.NSClassFromString('MRNowPlayingRequest'), out = $.NSFileHandle.fileHandleWithStandardOutput;
      const K = 'kMRMediaRemoteNowPlayingInfo';
      let last = null;
      // Leaves by itself if Overture is gone.
      while ($.getppid() !== 1) {
        let line = '{}', key = '{}';
        try {
          const p = R.localNowPlayingPlayerPath, i = R.localNowPlayingItem;
          if (!p.isNil() && !i.isNil()) {
            const d = i.nowPlayingInfo;
            const get = k => { const v = d.objectForKey(K + k); return v.isNil() ? null : ObjC.unwrap(v); };
            const ts = d.objectForKey(K + 'Timestamp'), art = d.objectForKey(K + 'ArtworkData');
            const info = { app: ObjC.unwrap(p.client.bundleIdentifier), playing: !!R.localIsPlaying, title: get('Title'), artist: get('Artist'),
              album: get('Album'), duration: Number(get('Duration')) || 0, elapsed: Number(get('ElapsedTime')) || 0,
              at: ts.isNil() ? 0 : ts.timeIntervalSince1970 };
            const id = k => Number(get(k)) || undefined, link = String(get('ArtworkIdentifier') || '');
            info.song = id('iTunesStoreIdentifier'); info.album_ = id('AlbumiTunesStoreAdamIdentifier'); info.artist_ = id('ArtistiTunesStoreAdamIdentifier');
            info.explicit = !!Number(get('IsExplicitTrack')); info.station = get('RadioStationName') || undefined;
            if (link.startsWith('https://')) info.artURL = link;
            const size = art.isNil() ? 0 : Number(art.length);
            key = JSON.stringify(info) + size;
            if (key !== last) { if (size > 0 && !info.artURL) info.art = ObjC.unwrap(art.base64EncodedStringWithOptions(0)); line = JSON.stringify(info); }
          }
        } catch (e) {}
        if (key !== last) { last = key; out.writeData($(line + '\\n').dataUsingEncoding(4)); }
        $.NSThread.sleepForTimeInterval(R.localIsPlaying ? 1 : 2);
      }
    }
    """
}

/// Presses the keyboard's media keys, which reach any app. macOS wants Accessibility for that.
@MainActor
enum MediaKeys {
    static func send(_ command: PlayerBridge.Command) {
        let key: Int
        switch command {
        case .playPause: key = 16
        case .next: key = 17
        case .previous: key = 18
        default: return
        }
        guard AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) else { return }
        for down in [true, false] {
            let event = NSEvent.otherEvent(with: .systemDefined, location: .zero, modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00),
                                           timestamp: 0, windowNumber: 0, context: nil, subtype: 8, data1: key << 16 | (down ? 0xA : 0xB) << 8, data2: -1)
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
