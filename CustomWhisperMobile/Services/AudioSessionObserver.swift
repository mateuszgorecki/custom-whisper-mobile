import AVFoundation
import Foundation

/// Nasłuchuje zdarzeń, które przerywają nagrywanie: połączeń, alarmów, Siri
/// oraz zniknięcia wejścia audio.
///
/// Wszystkie kończą się tym samym: finalizacją bieżącego dyktowania. Bez tego
/// `AVAudioEngine` zostaje w stanie zombie i kolejne nagranie nie rusza.
@MainActor
final class AudioSessionObserver {

    private let onInterrupt: () async -> Void

    init(onInterrupt: @escaping () async -> Void) {
        self.onInterrupt = onInterrupt
    }

    func startObserving() {
        let center = NotificationCenter.default

        center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: raw),
                type == .began
            else { return }
            // `.ended` świadomie ignorujemy: przerwanie = stop, nie pauza.
            Task { @MainActor in await self?.onInterrupt() }
        }

        center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
            else { return }

            // Tylko zniknięcie wejścia. `.newDeviceAvailable` NIE trafia tutaj
            // celowo: przychodzi też przy aktywacji sesji i w chwili, gdy
            // słuchawki dopiero się łączą, więc reagowanie na nie ubijało
            // dopiero rozpoczęte nagranie. Jeśli punkt 12 listy kontrolnej
            // (zadanie 18) pokaże, że wpięcie AirPodsów w trakcie psuje
            // nagrywanie, dopisz tutaj `.newDeviceAvailable` — ale dopiero po
            // takim dowodzie, nie zapobiegawczo.
            switch reason {
            case .oldDeviceUnavailable:
                Task { @MainActor in await self?.onInterrupt() }
            default:
                break
            }
        }
    }
}
