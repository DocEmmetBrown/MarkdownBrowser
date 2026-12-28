import Foundation
import Observation
import Sparkle

/// Checks for and installs updates with Sparkle, from the appcast that the release workflow publishes.
/// Only Release builds set a feed URL; elsewhere the updater never starts and the update UI is hidden.
@Observable
final class AppUpdater: NSObject {
    static let shared = AppUpdater()

    /// Appcast channel of pre-release builds (tags like v1.2.0-rc1), see scripts/publish-appcast.sh.
    nonisolated static let prereleaseChannel = "prerelease"

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?

    private(set) var canCheckForUpdates = false

    var automaticallyChecksForUpdates = false {
        didSet { controller?.updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates }
    }

    var automaticallyDownloadsUpdates = false {
        didSet { controller?.updater.automaticallyDownloadsUpdates = automaticallyDownloadsUpdates }
    }

    /// Whether this build checks for updates; false until start() and in builds without a feed URL.
    private(set) var isAvailable = false

    private override init() {
        super.init()
    }

    /// Starts checking for updates in builds with a feed URL; call once the app has finished launching.
    func start() {
        let feedURL = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? ""
        guard controller == nil, !feedURL.isEmpty else { return }

        let controller = SPUStandardUpdaterController(
            startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil)
        self.controller = controller
        isAvailable = true
        let updater = controller.updater
        automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        canCheckObservation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
            let canCheck = updater.canCheckForUpdates
            MainActor.assumeIsolated { self?.canCheckForUpdates = canCheck }
        }
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    /// Re-reads settings that Sparkle may change itself, such as after its permission prompt.
    func refresh() {
        guard let updater = controller?.updater else { return }
        if automaticallyChecksForUpdates != updater.automaticallyChecksForUpdates {
            automaticallyChecksForUpdates = updater.automaticallyChecksForUpdates
        }
        if automaticallyDownloadsUpdates != updater.automaticallyDownloadsUpdates {
            automaticallyDownloadsUpdates = updater.automaticallyDownloadsUpdates
        }
    }
}

extension AppUpdater: SPUUpdaterDelegate {
    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        Self.allowedChannels
    }

    /// Channels offered besides the default one, which carries final releases.
    nonisolated static var allowedChannels: Set<String> {
        AppSettings.includePrereleaseUpdates ? [prereleaseChannel] : []
    }
}
