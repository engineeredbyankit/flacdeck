import Combine
import Foundation
import Sparkle

/// Updates through Sparkle (sparkle-project.org). FlacDeck reads appcast.xml from the
/// latest GitHub release (SUFeedURL in FlacDeck-Info.plist) and installs an update only
/// when it's signed with FlacDeck's update key (SUPublicEDKey there too), or when the new
/// app has the same Apple signature as this one (Sparkle's way to allow a key change).
/// Sparkle asks on the second launch whether to look for updates by itself; then it looks
/// once a day.
@Observable
final class Updates {
    /// A debug build on test data doesn't start Sparkle, which keeps its state in the real settings.
    @ObservationIgnored private let controller = SPUStandardUpdaterController(
        startingUpdater: !AppPaths.usesTestData, updaterDelegate: nil, userDriverDelegate: nil)
    @ObservationIgnored private var watches: Set<AnyCancellable> = []

    /// False while a check or an update is already going, so the menu item waits.
    private(set) var canCheck = false
    /// Settings → General. Sparkle keeps it in FlacDeck's settings, so it lasts.
    var checksAutomatically = false {
        didSet {
            if controller.updater.automaticallyChecksForUpdates != checksAutomatically {
                controller.updater.automaticallyChecksForUpdates = checksAutomatically
            }
        }
    }

    init() {
        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in self?.canCheck = value }
            .store(in: &watches)
        // It also changes when the user answers Sparkle's question on the second launch.
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                if self?.checksAutomatically != value {
                    self?.checksAutomatically = value
                }
            }
            .store(in: &watches)
    }

    /// FlacDeck → Check for Updates…
    func checkNow() {
        controller.checkForUpdates(nil)
    }
}
