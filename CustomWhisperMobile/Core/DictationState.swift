import Foundation

enum DictationState: Equatable {
    /// Model niegotowy do użycia. `needsDownload == true` oznacza brak plików na
    /// dysku (~600 MB do pobrania); `false` oznacza pliki obecne, ale model
    /// wyładowany z pamięci — wczytanie trwa sekundy i nie wymaga sieci.
    case modelUnavailable(needsDownload: Bool)
    case preparingModel(Double)
    case idle
    case recording
    case finalizing
    case error(String)

    var isRecording: Bool { self == .recording }

    /// Stany, w których mikrofon jest potrzebny. Bramka pobierania modelu i
    /// ekran błędu mają sens także bez zgody, więc ich nie blokujemy.
    var needsMicrophone: Bool {
        switch self {
        case .idle, .recording, .finalizing: return true
        case .modelUnavailable, .preparingModel, .error: return false
        }
    }

    var statusText: String {
        switch self {
        case .modelUnavailable(let needsDownload):
            return needsDownload ? "Pobierz model" : "Wczytaj model"
        case .preparingModel(let progress):
            return "Przygotowuję model… \(Int(progress * 100))%"
        case .idle:      return "Gotowy"
        case .recording: return "Nagrywam…"
        case .finalizing: return "Kończę…"
        case .error(let message): return "Błąd: \(message)"
        }
    }
}
