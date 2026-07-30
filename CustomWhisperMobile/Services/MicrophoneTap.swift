import AVFoundation
import Foundation

enum MicrophoneError: LocalizedError {
    case permissionDenied
    case noInput

    var errorDescription: String? {
        switch self {
        case .permissionDenied:
            return "Brak dostępu do mikrofonu. Włącz go w Ustawieniach."
        case .noInput:
            return "Nie znaleziono wejścia audio."
        }
    }
}

/// Sesja audio i tap na wejściu mikrofonu.
///
/// Trzy decyzje, które wyglądają na drobiazgi, a każda ma swoją bliznę:
///
/// 1. **Bufor jest kopiowany.** `installTap` daje bufor ważny tylko na czas
///    wywołania bloku. Przekazany dalej bez kopii zostaje w międzyczasie
///    nadpisany przez silnik audio — dostajemy śmieci albo crash.
/// 2. **Brak skoku na główny aktor dla audio.** Handler jest `@Sendable` i woła
///    się wprost z wątku audio; o kolejność dba jeden kanał w koordynatorze.
///    Poziom RMS liczymy na miejscu, żeby nie wozić bufora dwa razy.
/// 3. **`setCategory` bez opcji.** `.duckOthers` nie jest przewidziane dla
///    kategorii `.record` i potrafi rzucić błąd -50, co w apce wygląda jak
///    problem ze zgodą na mikrofon.
///
/// Formatu nie konwertujemy — `StreamingAsrManager.streamAudio` robi to sam
/// (`AudioConverter` w środku FluidAudio).
final class MicrophoneTap: AudioTapping, @unchecked Sendable {

    private var engine: AVAudioEngine?

    static func permissionStatus() -> AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start(
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) throws {
        guard engine == nil else { return }
        guard Self.permissionStatus() == .granted else {
            throw MicrophoneError.permissionDenied
        }

        let session = AVAudioSession.sharedInstance()
        // `.measurement` wyłącza przetwarzanie systemowe i daje ASR surowy sygnał.
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw MicrophoneError.noInput }

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            onLevel(Self.rms(of: buffer))
            guard let copy = Self.copy(of: buffer) else { return }
            onBuffer(copy)
        }

        engine.prepare()
        try engine.start()
        self.engine = engine
    }

    func stop() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        try? AVAudioSession.sharedInstance()
            .setActive(false, options: .notifyOthersOnDeactivation)
    }

    /// Głęboka kopia bufora: pamięć z tapa przestaje być nasza w chwili wyjścia
    /// z bloku. Trzy warianty formatu, bo `outputFormat(forBus:)` zwraca to, co
    /// da sprzęt, a nie to, co nam wygodne.
    private static func copy(of buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.frameLength > 0,
              let copy = AVAudioPCMBuffer(
                pcmFormat: buffer.format, frameCapacity: buffer.frameLength
              )
        else { return nil }

        copy.frameLength = buffer.frameLength
        let channels = Int(buffer.format.channelCount)
        let frames = Int(buffer.frameLength)

        if let source = buffer.floatChannelData, let target = copy.floatChannelData {
            for channel in 0..<channels {
                target[channel].update(from: source[channel], count: frames)
            }
            return copy
        }
        if let source = buffer.int16ChannelData, let target = copy.int16ChannelData {
            for channel in 0..<channels {
                target[channel].update(from: source[channel], count: frames)
            }
            return copy
        }
        if let source = buffer.int32ChannelData, let target = copy.int32ChannelData {
            for channel in 0..<channels {
                target[channel].update(from: source[channel], count: frames)
            }
            return copy
        }
        return nil
    }

    private static func rms(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?.pointee else { return 0 }
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<count { sum += channel[i] * channel[i] }
        return (sum / Float(count)).squareRoot()
    }
}
