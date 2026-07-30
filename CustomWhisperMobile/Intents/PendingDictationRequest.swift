import Foundation

/// Most między App Intentem a cyklem życia sceny.
///
/// `perform()` intentu potrafi wykonać się, zanim apka jest realnie na
/// pierwszym planie, a `AVAudioSession` nie pozwoli wtedy wystartować
/// nagrywania. Intent więc tylko stawia flagę, a nagrywanie rusza dopiero
/// w `scenePhase == .active`.
final class PendingDictationRequest: @unchecked Sendable {

    static let shared = PendingDictationRequest()

    /// Ścieżka natychmiastowa: apka jest już na pierwszym planie, więc żadne
    /// przejście `scenePhase` nie nadejdzie.
    static let didRequestNotification = Notification.Name(
        "CustomWhisperMobile.didRequestDictation"
    )

    /// Zgłoszenie starsze niż to okno przepada. Bez terminu ważności flaga
    /// zapisana przed pobraniem modelu odpaliłaby nagrywanie kwadrans później,
    /// przy zupełnie innej okazji.
    private let timeToLive: TimeInterval = 20

    private let lock = NSLock()
    private var requestedAt: Date?

    private init() {}

    func markPending(now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        requestedAt = now
    }

    /// Zwraca `true` co najwyżej raz na zgłoszenie i tylko w terminie.
    func consume(now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let requestedAt else { return false }
        self.requestedAt = nil
        return now.timeIntervalSince(requestedAt) <= timeToLive
    }
}
