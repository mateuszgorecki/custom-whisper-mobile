import UIKit

/// Prosi iOS o kilkanaście sekund na dokończenie transkrypcji po zejściu apki
/// z pierwszego planu. Bez tego proces bywa zawieszany w środku `finish()`.
///
/// `beginBackgroundTask` może zwrócić `.invalid` — wtedy po prostu nie mamy
/// dodatkowego czasu i finalizacja jest wyścigiem z zawieszeniem. Nie jest to
/// powód, żeby przerywać: migawka do schowka zdążyła się już zapisać.
@MainActor
final class BackgroundActivity: BackgroundActivityGranting {

    private var identifier: UIBackgroundTaskIdentifier = .invalid

    func begin(_ name: String) {
        guard identifier == .invalid else { return }
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            // Wygaśnięcie: zasób trzeba zwrócić, inaczej watchdog ubija apkę.
            Task { @MainActor [weak self] in self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
