import AVFoundation
import Foundation

/// Źródło buforów audio z mikrofonu.
///
/// Handlery przyjmuje `start()`, a nie mutowalne właściwości, i są `@Sendable`,
/// bo bufory przychodzą z wątku audio, nie z głównego aktora. Ustawienie ich
/// w jednym miejscu z uruchomieniem silnika likwiduje okno, w którym tap już
/// żyje, a odbiorcy jeszcze nie ma.
protocol AudioTapping: AnyObject, Sendable {
    func start(
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) throws
    func stop()
}

/// Silnik ASR. Implementacja produkcyjna opakowuje StreamingAsrManager.
protocol Transcribing: AnyObject, Sendable {
    func start() async throws
    func stream(_ buffer: AVAudioPCMBuffer) async
    var updates: AsyncStream<TranscriptUpdate> { get async }
    func finish() async throws -> String
    func cancel() async
}

protocol ClipboardWriting: AnyObject {
    func write(_ text: String)
}

/// Szkic niedokończonego dyktowania, przeżywający ubicie apki.
protocol DraftStoring: AnyObject {
    func save(_ text: String)
    func load() -> String?
    func clear()
}

/// Zapis do historii. `@MainActor` i synchronicznie — zapis odroczony do
/// osobnego `Task` może nigdy nie wykonać się, gdy iOS zawiesza proces po
/// swipe oucie, a wtedy transkrypcja znika z historii.
@MainActor
protocol RecordStoring: AnyObject {
    func save(text: String, audioDuration: TimeInterval)
}

/// Zasób tła na czas finalizacji. Bez niego iOS może zawiesić proces w środku
/// `finish()` po swipe oucie. Wstrzykiwany protokołem, żeby kolejność
/// „begin → finish → zapisy → end" dała się przetestować bez UIKit.
@MainActor
protocol BackgroundActivityGranting: AnyObject {
    func begin(_ name: String)
    func end()
}
