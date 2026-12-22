// Adapted from Phosphene (https://github.com/kageroumado/phosphene), MIT License. See THIRD_PARTY_NOTICES.md.
import ExtensionFoundation
import Foundation
import OSLog
import Security

let log = Logger(subsystem: "dev.patrickjak.overture", category: "wallpaper")

/// macOS runs this inside its own wallpaper, which is also what the lock screen draws beneath the
/// clock, the profile picture and the password field. It draws nothing itself: it shows a layer
/// that lives in Overture, over a still for when Overture isn't running.
@main
final class WallpaperExtension: NSObject, AppExtension {
    override required init() {
        super.init()
        guard dlopen("/System/Library/PrivateFrameworks/WallpaperExtensionKit.framework/WallpaperExtensionKit", RTLD_LAZY) != nil else {
            log.error("WallpaperExtensionKit is missing: \(String(cString: dlerror()))")
            return
        }
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), nil, { _, _, _, _, _ in
            Surfaces.queue.async { Surfaces.shared.reload() }
        }, LiveWallpaper.changed as CFString, nil, .deliverImmediately)
    }

    var configuration: some AppExtensionConfiguration { Connections() }
}

private struct Connections: AppExtensionConfiguration {
    private static let classNames = [
        "WallpaperIDXPC", "WallpaperCreationRequestXPC", "WallpaperUpdateRequestXPC", "WallpaperRemoteContextXPC", "WallpaperSnapshotXPC",
        "WallpaperContentTypeSetXPC", "WallpaperChoiceIDXPC", "WallpaperChoiceIDsXPC", "WallpaperExtensionChoiceRequestXPC",
        "WallpaperChoiceRequestAdditionResultXPC", "WallpaperDebugRequestXPC", "WallpaperDebugResponseXPC", "WallpaperMigrationVersionXPC",
        "WallpaperSettingsViewModelsXPC", "AuditTokenXPC",
    ]

    func accept(connection: NSXPCConnection) -> Bool {
        guard isFromApple(connection) else { return false }
        let exported = NSXPCInterface(with: WallpaperExtensionXPCProtocol.self)
        let classes = NSMutableSet(array: [NSString.self, NSNumber.self, NSData.self, NSArray.self, NSDictionary.self, NSURL.self, NSError.self])
        for name in Self.classNames {
            if let found = objc_getClass(name) { classes.add(found) } else { log.error("\(name) is missing") }
        }
        // Everything macOS sends is one of its own classes, which have to be allowed argument by argument.
        typealias Handler = WallpaperHandler
        let arguments: [(Selector, [Int], reply: Bool)] = [
            (#selector(Handler.acquire(withId:request:reply:)), [0, 1], true),
            (#selector(Handler.update(withId:request:reply:)), [0, 1], false),
            (#selector(Handler.invalidate(withId:reply:)), [0], false),
            (#selector(Handler.snapshot(withId:reply:)), [0], true),
            (#selector(Handler.provideSettingsViewModels(withContentTypes:reply:)), [0], true),
            (#selector(Handler.addChoiceRequest(withChoiceRequest:onBehalfOfProcess:reply:)), [0, 1], true),
            (#selector(Handler.removeChoiceRequest(withChoiceRequest:reply:)), [0], false),
            (#selector(Handler.selectedChoicesDidChange(for:reply:)), [0], false),
            (#selector(Handler.invokeContextMenuAction(withMenuItemID:groupItemID:reply:)), [0, 1], false),
            (#selector(Handler.isChoiceDownloaded(with:reply:)), [0], false),
            (#selector(Handler.download(withChoiceID:reply:)), [0], false),
            (#selector(Handler.pauseDownload(for:reply:)), [0], false),
            (#selector(Handler.cancelDownload(for:reply:)), [0], false),
            (#selector(Handler.resumeDownload(for:reply:)), [0], false),
            (#selector(Handler.removeDownload(for:reply:)), [0], false),
            (#selector(Handler.migrateSelectedChoice(for:reply:)), [0], true),
            (#selector(Handler.migrate(from:to:reply:)), [0, 1], false),
            (#selector(Handler.skipShuffledContent(withId:reply:)), [0], false),
            (#selector(Handler.canSkipShuffledContent(withId:reply:)), [0], false),
            (#selector(Handler.handleDebugRequest(for:reply:)), [0], true),
            (#selector(Handler.handleNotification(withNamed:reply:)), [0], false),
        ]
        let allowed = classes as! Set<AnyHashable>
        for (selector, indexes, reply) in arguments {
            for index in indexes { exported.setClasses(allowed, for: selector, argumentIndex: index, ofReply: false) }
            if reply { exported.setClasses(allowed, for: selector, argumentIndex: 0, ofReply: true) }
        }
        connection.exportedInterface = exported
        connection.remoteObjectInterface = NSXPCInterface(with: WallpaperExtensionProxyXPCProtocol.self)
        connection.exportedObject = WallpaperHandler()
        connection.resume()
        return true
    }

    /// Only macOS itself has any business here. If the caller can't be identified at all, an
    /// update has changed how that works, and the wallpaper should still appear.
    private func isFromApple(_ connection: NSXPCConnection) -> Bool {
        guard connection.responds(to: NSSelectorFromString("auditToken")) else { return true }
        var token = connection.auditToken, code: SecCode?, requirement: SecRequirement?
        let attributes = [kSecGuestAttributeAudit: withUnsafeBytes(of: &token) { Data($0) }] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess, let requirement else { return true }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }
}
