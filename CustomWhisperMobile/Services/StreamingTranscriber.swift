import AVFoundation
import Foundation
import FluidAudio

enum TranscriberError: LocalizedError {
    case modelNotLoaded

    var errorDescription: String? {
        switch self {
        case .modelNotLoaded: return "Model nie jest wczytany."
        }
    }
}

/// Opakowuje `StreamingAsrManager` i tłumaczy jego typ update'u na nasz
/// `TranscriptUpdate`. To jedyne miejsce w apce, które wie o FluidAudio poza
/// `ModelStore` — podmiana silnika na WhisperKit oznacza napisanie drugiej
/// implementacji `Transcribing` i nic więcej.
final class StreamingTranscriber: Transcribing, @unchecked Sendable {

    private let modelProvider: @Sendable () async -> AsrModels?

    private let lock = NSLock()
    private var manager: StreamingAsrManager?
    private var cachedUpdates: AsyncStream<TranscriptUpdate>?
    private var bridge: Task<Void, Never>?

    init(modelProvider: @escaping @Sendable () async -> AsrModels?) {
        self.modelProvider = modelProvider
    }

    func start() async throws {
        guard let models = await modelProvider() else {
            throw TranscriberError.modelNotLoaded
        }

        // Okno bierzemy z `AppConstants`, nie z `.streaming`: domyślne 11 s
        // oznacza pierwszy tekst po ~13 s mówienia, a celujemy w najniższą
        // wartość, którą A16 wyrabia. `minContextForConfirmation` musi zjechać
        // razem z oknem, inaczej przy 3 s nic nigdy nie zostanie potwierdzone
        // przed dziesiątą sekundą i cały tekst wisiałby jako hipoteza.
        let config = StreamingAsrConfig(
            chunkSeconds: AppConstants.streamingChunkSeconds,
            hypothesisChunkSeconds: 1.0,
            leftContextSeconds: 2.0,
            rightContextSeconds: 2.0,
            minContextForConfirmation: min(10.0, AppConstants.streamingChunkSeconds),
            confirmationThreshold: 0.80
        )

        let manager = StreamingAsrManager(config: config)

        // Kolejność jest krytyczna: strumień PRZED start(), inaczej pierwsze
        // update'y lecą w nieistniejącą kontynuację.
        let source = await manager.transcriptionUpdates
        let (stream, continuation) = AsyncStream<TranscriptUpdate>.makeStream()
        let bridge = Task {
            for await update in source {
                continuation.yield(
                    TranscriptUpdate(text: update.text, isConfirmed: update.isConfirmed)
                )
            }
            continuation.finish()
        }

        do {
            try await manager.start(models: models, source: .microphone)
        } catch {
            bridge.cancel()
            continuation.finish()
            throw error
        }

        lock.withLock {
            self.manager = manager
            self.cachedUpdates = stream
            self.bridge = bridge
        }
    }

    func stream(_ buffer: AVAudioPCMBuffer) async {
        let manager = lock.withLock { self.manager }
        await manager?.streamAudio(buffer)
    }

    /// Zawsze ten sam strumień dla danej sesji — patrz uwaga o nadpisywaniu
    /// kontynuacji w `StreamingAsrManager`.
    var updates: AsyncStream<TranscriptUpdate> {
        get async {
            if let cached = lock.withLock({ cachedUpdates }) { return cached }
            return AsyncStream { $0.finish() }
        }
    }

    func finish() async throws -> String {
        let manager = lock.withLock { self.manager }
        guard let manager else { return "" }

        let text = try await manager.finish()
        // `finish()` zostawia strumień update'ów otwarty.
        await manager.cancel()
        clear()
        return text
    }

    func cancel() async {
        let manager = lock.withLock { self.manager }
        await manager?.cancel()
        clear()
    }

    private func clear() {
        lock.withLock {
            manager = nil
            cachedUpdates = nil
            bridge?.cancel()
            bridge = nil
        }
    }
}
