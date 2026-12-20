import UIKit

/// Pendant un long export (filigrane, sous-titres incrustés…) : garde l'écran allumé et demande
/// à iOS quelques minutes de plus si l'on quitte l'app, pour que l'export ne soit pas coupé net.
/// À utiliser depuis le fil principal.
final class LongTask {
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private static var active = 0

    func begin(_ name: String) {
        guard identifier == .invalid else { return }
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in self?.end() }
        Self.active += 1
        UIApplication.shared.isIdleTimerDisabled = true
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
        Self.active = max(0, Self.active - 1)
        if Self.active == 0 { UIApplication.shared.isIdleTimerDisabled = false }
    }

    deinit {
        let id = identifier
        if id != .invalid { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(id) } }
    }
}
