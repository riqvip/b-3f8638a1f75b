import UIKit

/// A little extra time from iOS for work that must not be cut off when the app isn't on screen:
/// the gap between two songs, or an answer the next song depends on.
@MainActor
final class BackgroundHold {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            // Before this returns: iOS ends an app that still holds its extra time after it.
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
