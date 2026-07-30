import AppIntents
import UIKit

struct StartDictationIntent: AppIntent {
    static var title: LocalizedStringResource = "Dyktuj"
    static var description = IntentDescription(
        "Otwiera CustomWhisper i zaczyna nagrywanie."
    )

    /// Konieczne: mikrofonu nie da się uruchomić z tła.
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingDictationRequest.shared.markPending()

        // Apka już na pierwszym planie: nie będzie przejścia scenePhase, więc
        // bez tego powiadomienia flaga wisiałaby do następnej aktywacji.
        if UIApplication.shared.applicationState == .active {
            NotificationCenter.default.post(
                name: PendingDictationRequest.didRequestNotification,
                object: nil
            )
        }
        return .result()
    }
}

/// Rejestruje skrót w Siri i Spotlight. Back Tapa **nie** obsługuje: tamta
/// lista bierze skróty z apki Skróty, więc wejście przez plecki telefonu
/// stawia się jednoczynnościowym skrótem (README, sekcja „Konfiguracja Back
/// Tapa"). Ten provider zostaje, bo daje „Hej Siri, dyktuj" za darmo.
struct DictationShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDictationIntent(),
            phrases: [
                "Dyktuj w \(.applicationName)",
                "Zacznij dyktowanie w \(.applicationName)"
            ],
            shortTitle: "Dyktuj",
            systemImageName: "mic.fill"
        )
    }
}
