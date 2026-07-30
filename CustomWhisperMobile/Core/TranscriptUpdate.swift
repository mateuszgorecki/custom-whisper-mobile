import Foundation

/// Nasz własny typ, celowo NIE `StreamingTranscriptionUpdate` z FluidAudio.
/// Dzięki temu testy koordynatora nie zależą od biblioteki, a podmiana silnika
/// na WhisperKit nie rusza ani koordynatora, ani jego testów.
struct TranscriptUpdate: Equatable, Sendable {
    let text: String
    let isConfirmed: Bool
}
