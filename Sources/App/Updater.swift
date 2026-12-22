import AppKit
import Observation
import Sparkle

/// Keeps Overture up to date with Sparkle, from the appcast attached to the latest GitHub release.
///
/// A new version never opens a window by itself: the menu bar panel and Settings mention it, and one
/// click installs it. Sparkle checks that the update is signed with our key and by the same developer.
@MainActor @Observable
final class Updater: NSObject {
    enum Check: Equatable { case idle, checking, upToDate, available(String), failed(String) }

    private(set) var check = Check.idle
    /// A newer version, found by any check.
    private(set) var availableVersion: String?
    private(set) var lastCheck: Date?
    private(set) var canCheck = false

    let currentVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    @ObservationIgnored private lazy var controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: self, userDriverDelegate: self)
    @ObservationIgnored private var observation: NSKeyValueObservation?

    var checksAutomatically: Bool {
        get { access(keyPath: \.checksAutomatically); return controller.updater.automaticallyChecksForUpdates }
        set { withMutation(keyPath: \.checksAutomatically) { controller.updater.automaticallyChecksForUpdates = newValue } }
    }
    var downloadsAutomatically: Bool {
        get { access(keyPath: \.downloadsAutomatically); return controller.updater.automaticallyDownloadsUpdates }
        set { withMutation(keyPath: \.downloadsAutomatically) { controller.updater.automaticallyDownloadsUpdates = newValue } }
    }

    func start() {
        // A build from Xcode stays as it is, rather than being swapped for the latest release.
        #if DEBUG
        guard CommandLine.arguments.contains("--updater") else { return }
        #endif
        controller.startUpdater()
        lastCheck = controller.updater.lastUpdateCheckDate
        observation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            MainActor.assumeIsolated { self?.canCheck = updater.canCheckForUpdates }
        }
    }

    /// Looks without opening any windows. The answer lands in `check`.
    func checkNow() {
        guard canCheck, check != .checking else { return }
        check = .checking
        controller.updater.checkForUpdateInformation()
    }

    /// Opens Sparkle's window, which shows what's new, downloads and installs it.
    func install() {
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    private func finish(_ result: Check) {
        if case .failed = result {} else { lastCheck = .now }
        if check == .checking { check = result }
    }
}

// Sparkle calls all of these on the main thread.
extension Updater: SPUUpdaterDelegate {
    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        MainActor.assumeIsolated { availableVersion = version; finish(.available(version)) }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: any Error) {
        // "No update" arrives as an error with a reason. Anything else means the check itself failed.
        let isUpToDate = (error as NSError).userInfo[SPUNoUpdateFoundReasonKey] != nil || (error as NSError).code == Int(SUError.noUpdateError.rawValue)
        let message = error.localizedDescription
        MainActor.assumeIsolated {
            if isUpToDate { availableVersion = nil }
            finish(isUpToDate ? .upToDate : .failed(message))
        }
    }

    nonisolated func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        guard (error as NSError).code != Int(SUError.noUpdateError.rawValue) else { return }
        let message = error.localizedDescription
        MainActor.assumeIsolated { log.error("Update: \(message)"); finish(.failed(message)) }
    }
}

extension Updater: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        let version = update.displayVersionString
        MainActor.assumeIsolated { availableVersion = version }
    }

    /// Overture lives in the menu bar, so an alert could otherwise open behind other windows.
    nonisolated func standardUserDriverWillShowModalAlert() { MainActor.assumeIsolated { NSApp.activate() } }
}
