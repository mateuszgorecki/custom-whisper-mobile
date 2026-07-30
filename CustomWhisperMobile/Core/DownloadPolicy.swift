import Foundation

enum DownloadDecision: Equatable {
    case allowed
    case notEnoughSpace(needBytes: Int64, freeBytes: Int64)
    case expensiveNetwork
    case offline
}

/// Czysta decyzja „wolno teraz pobierać 600 MB?". Wydzielona z `ModelStore`,
/// bo to jedyna część pobierania, którą da się przetestować bez sieci i dysku.
enum DownloadPolicy {

    static func decide(
        freeBytes: Int64,
        requiredBytes: Int64,
        isReachable: Bool,
        isExpensive: Bool,
        userAllowsExpensive: Bool
    ) -> DownloadDecision {
        guard isReachable else { return .offline }

        // Zapas 50%: pobrane pliki są jeszcze kompilowane przez CoreML, więc
        // szczyt zajętości dysku jest wyższy niż sam rozmiar modelu.
        let needed = requiredBytes + requiredBytes / 2
        guard freeBytes >= needed else {
            return .notEnoughSpace(needBytes: needed, freeBytes: freeBytes)
        }

        // Kolejność ma znaczenie: pytanie o komórkę zadajemy tylko wtedy, gdy
        // pobranie ma szansę się udać.
        if isExpensive && !userAllowsExpensive { return .expensiveNetwork }
        return .allowed
    }
}
