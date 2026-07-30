import AVFoundation
import Foundation
@testable import CustomWhisperMobile

/// Wspólny rejestr kolejności wywołań. Pozwala sprawdzić nie tylko CZY coś
/// się stało, ale w JAKIEJ kolejności — co jest częścią kontraktu stopu.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    func append(_ entry: String) {
        lock.lock(); defer { lock.unlock() }
        storage.append(entry)
    }

    var entries: [String] {
        lock.lock(); defer { lock.unlock() }
        return storage
    }
}

final class FakeTap: AudioTapping, @unchecked Sendable {
    let log: CallLog
    var startError: Error?

    private let lock = NSLock()
    private var bufferHandler: (@Sendable (AVAudioPCMBuffer) -> Void)?
    private var levelHandler: (@Sendable (Float) -> Void)?
    private var running = false

    init(log: CallLog = CallLog()) { self.log = log }

    var isRunning: Bool { lock.withLock { running } }

    func start(
        onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) throws {
        if let startError { throw startError }
        lock.withLock {
            bufferHandler = onBuffer
            levelHandler = onLevel
            running = true
        }
        log.append("tap.start")
    }

    func stop() {
        lock.withLock {
            bufferHandler = nil
            levelHandler = nil
            running = false
        }
        log.append("tap.stop")
    }

    /// Pomocnik testowy: wypchnij bufor tak, jakby przyszedł z mikrofonu.
    /// `frames` służy jako znacznik tożsamości bufora w testach kolejności.
    func emitBuffer(frames: AVAudioFrameCount = 1600) {
        let handler = lock.withLock { bufferHandler }
        handler?(Self.makeBuffer(frames: frames))
    }

    func emitLevel(_ value: Float) {
        let handler = lock.withLock { levelHandler }
        handler?(value)
    }

    /// Pomocnik testowy: pusty bufor 16 kHz mono.
    static func makeBuffer(frames: AVAudioFrameCount = 1600) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(
            commonFormat: .pcmFormatFloat32, sampleRate: 16_000,
            channels: 1, interleaved: false
        )!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        return buffer
    }
}

final class FakeTranscriber: Transcribing, @unchecked Sendable {
    let log: CallLog
    var finalText = ""
    var finishError: Error?

    /// Gdy `true`, pierwszy bufor jest obsługiwany z opóźnieniem. Test kolejności
    /// bez tego przechodzi także w zepsutej implementacji: dopiero wolny pierwszy
    /// bufor pokazuje, czy kanał jest szeregowy, czy to wyścig osobnych `Task`ów.
    var slowFirstBuffer = false

    private let lock = NSLock()
    private var frames: [AVAudioFrameCount] = []

    var streamedFrames: [AVAudioFrameCount] { lock.withLock { frames } }
    var streamedBuffers: Int { streamedFrames.count }

    private let (stream, continuation) = AsyncStream<TranscriptUpdate>.makeStream()

    init(log: CallLog = CallLog()) { self.log = log }

    var updates: AsyncStream<TranscriptUpdate> {
        get async { stream }
    }

    func start() async throws { log.append("asr.start") }

    func stream(_ buffer: AVAudioPCMBuffer) async {
        let isFirst = lock.withLock { frames.isEmpty }
        if isFirst && slowFirstBuffer {
            try? await Task.sleep(for: .milliseconds(80))
        }
        lock.withLock { frames.append(buffer.frameLength) }
    }

    func finish() async throws -> String {
        log.append("asr.finish")
        if let finishError { throw finishError }
        return finalText
    }

    func cancel() async { log.append("asr.cancel") }

    /// Pomocnik testowy: wypchnij update tak, jakby przyszedł z silnika.
    func emit(_ text: String, confirmed: Bool) {
        continuation.yield(TranscriptUpdate(text: text, isConfirmed: confirmed))
    }
}

final class FakeClipboard: ClipboardWriting {
    let log: CallLog
    private(set) var written: [String] = []

    init(log: CallLog = CallLog()) { self.log = log }

    func write(_ text: String) {
        written.append(text)
        log.append("clipboard.write")
    }
}

final class FakeDraftStore: DraftStoring {
    let log: CallLog
    var stored: String?

    init(log: CallLog = CallLog()) { self.log = log }

    func save(_ text: String) { stored = text; log.append("draft.save") }
    func load() -> String? { stored }
    func clear() { stored = nil; log.append("draft.clear") }
}

@MainActor
final class FakeRecordStore: RecordStoring {
    let log: CallLog
    private(set) var saved: [(text: String, duration: TimeInterval)] = []

    init(log: CallLog = CallLog()) { self.log = log }

    func save(text: String, audioDuration: TimeInterval) {
        saved.append((text, audioDuration))
        log.append("record.save")
    }
}

@MainActor
final class FakeBackgroundActivity: BackgroundActivityGranting {
    let log: CallLog
    private(set) var beginCount = 0
    private(set) var endCount = 0

    init(log: CallLog = CallLog()) { self.log = log }

    func begin(_ name: String) {
        beginCount += 1
        log.append("bg.begin")
    }

    func end() {
        endCount += 1
        log.append("bg.end")
    }
}
