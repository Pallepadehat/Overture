// Adapted from Phosphene (https://github.com/kageroumado/phosphene), MIT License. See THIRD_PARTY_NOTICES.md.
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Overture's entry in System Settings. macOS decodes these by name, so they mirror its private types.
enum SettingsModels {
    struct Models: Codable { var desktop: Model?; var screenSaver: Model? }
    struct Model: Codable { var groups: [Group]; var refreshPolicy = Refresh.default; var isModificationDisabled = false }
    enum Refresh: Codable { case `default` }
    enum Disposability: Codable { case none }
    enum Badge: Codable { case none }
    enum Thumbnail: Codable { case image(url: URL) }
    struct ID: Codable { var id: String }
    struct Menu: Codable { var items: [String] = [] }
    struct Group: Codable {
        var id: ID, items: [Item], localizedName: String
        var disposability = Disposability.none, sortOrder = -100, sortID: ID?, shouldHideItemLabels = false, contextMenu = Menu()
    }
    struct ChoiceID: Codable { var id: String; var descriptor: Descriptor }
    struct Descriptor: Codable { var provider: String, identifier: String, files: [URL], configuration: Data }
    struct Item: Codable {
        var id: ChoiceID, localizedName: String, thumbnail: Thumbnail, choice: Choice
        var contentBadge = Badge.none, showInTopLevel = true, sortOrder = 0, disposability = Disposability.none, contextMenu = Menu()
    }
    struct Choice: Codable {
        var id: ChoiceID, provider: String, identifier: String, name: String, localizedDescription: String, thumbnail: Thumbnail
        var isDownloaded = true, options: [String] = []
    }

    static func make() -> AnyObject? {
        var groups: [Group] = []
        if let picture = thumbnail() {
            let id = ChoiceID(id: LiveWallpaper.choice, descriptor: .init(provider: LiveWallpaper.extensionID, identifier: LiveWallpaper.choice,
                                                                          files: [], configuration: Data(LiveWallpaper.choice.utf8)))
            let choice = Choice(id: id, provider: LiveWallpaper.extensionID, identifier: LiveWallpaper.choice, name: "Overture",
                                localizedDescription: "The wallpaper you chose in Overture", thumbnail: .image(url: picture))
            groups = [Group(id: ID(id: "overture"), items: [Item(id: id, localizedName: "Overture", thumbnail: .image(url: picture), choice: choice)],
                            localizedName: "Overture", sortID: ID(id: "com.apple.wallpaper.aerials"))]
        }
        return convert(Models(desktop: Model(groups: groups), screenSaver: nil))
    }

    /// Kept in the extension's own folder, which System Settings can read.
    private static func thumbnail() -> URL? {
        guard let name = LiveWallpaper.load().displays.values.lazy.compactMap(\.still).first, let image = Still.load(name, side: 640) else { return nil }
        let file = URL.documentsDirectory.appending(path: "thumbnail.png")
        guard let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, nil)
        return CGImageDestinationFinalize(target) ? file : nil
    }

    /// Archives our copy and reads it back as the real thing. The data never leaves this function.
    private static func convert(_ models: Models) -> AnyObject? {
        guard let real = objc_getClass("WallpaperSettingsViewModelsXPC") as? AnyClass,
              let data = try? NSKeyedArchiver.archivedData(withRootObject: ArchivedModels(models), requiringSecureCoding: false),
              let reader = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        reader.requiresSecureCoding = false
        reader.decodingFailurePolicy = .setErrorAndReturn
        reader.setClass(real, forClassName: "OvertureArchivedModels")
        defer { reader.finishDecoding() }
        let result = reader.decodeObject(forKey: NSKeyedArchiveRootObjectKey)
        if let error = reader.error { log.error("Settings entry: \(error)") }
        return result as AnyObject?
    }
}

@objc(OvertureArchivedModels)
private final class ArchivedModels: NSObject, NSCoding {
    let value: SettingsModels.Models
    init(_ value: SettingsModels.Models) { self.value = value }
    required init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) { try? (coder as? NSKeyedArchiver)?.encodeEncodable(value, forKey: "WallpaperSettingsViewModels") }
}
