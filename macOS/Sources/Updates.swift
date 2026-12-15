import SwiftUI
import Combine
import Sparkle

/// In-app updates, through Sparkle (https://sparkle-project.org).
/// New versions are published as GitHub releases. Once a day, and from Clean Page > Check for Updates…,
/// the app reads appcast.xml from the newest release (SUFeedURL in Info.plist). Sparkle only installs an
/// update whose signature matches the public key in Info.plist (SUPublicEDKey); the private key is
/// kept in the owner's Keychain and in GitHub's encrypted secrets, never in the code.
final class Updates: ObservableObject {
    static let shared = Updates()

    /// False until the update key has been set up ("Set Up Updates.command"); the menu item is hidden until then.
    let available: Bool
    @Published private(set) var canCheck = false
    private var controller: SPUStandardUpdaterController?

    private init() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
        available = Data(base64Encoded: key)?.count == 32
    }

    /// Called once the app has finished launching.
    func start() {
        guard available, controller == nil else { return }
        let c = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
        controller = c
        c.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .assign(to: &$canCheck)
    }

    func checkForUpdates() { controller?.checkForUpdates(nil) }
}

/// "Check for Updates…" in the Clean Page menu.
struct CheckForUpdatesButton: View {
    @ObservedObject private var updates = Updates.shared

    var body: some View {
        if updates.available {
            Button("Check for Updates…") { updates.checkForUpdates() }
                .disabled(!updates.canCheck)
        }
    }
}
