import AVFoundation
import Foundation
import Testing
@testable import CustomWhisperMobile

@MainActor
@Suite("DictationCoordinator — start i stop")
struct DictationCoordinatorStartStopTests {

    struct Rig {
        let coordinator: DictationCoordinator
        let tap: FakeTap
        let asr: FakeTranscriber
        let clipboard: FakeClipboard
        let drafts: FakeDraftStore
        let records: FakeRecordStore
        let background: FakeBackgroundActivity
        let log: CallLog
    }

    static func makeRig() -> Rig {
        let log = CallLog()
        let tap = FakeTap(log: log)
        let asr = FakeTranscriber(log: log)
        let clipboard = FakeClipboard(log: log)
        let drafts = FakeDraftStore(log: log)
        let records = FakeRecordStore(log: log)
        let background = FakeBackgroundActivity(log: log)
        let coordinator = DictationCoordinator(
            tap: tap, transcriber: asr, clipboard: clipboard,
            drafts: drafts, records: records, background: background
        )
        return Rig(coordinator: coordinator, tap: tap, asr: asr,
                   clipboard: clipboard, drafts: drafts, records: records,
                   background: background, log: log)
    }

    @Test("start bez gotowego modelu nie nagrywa")
    func startWithoutModelDoesNothing() async {
        let rig = Self.makeRig()
        await rig.coordinator.start()

        #expect(rig.coordinator.state == .modelUnavailable(needsDownload: true))
        #expect(!rig.tap.isRunning)
        #expect(rig.log.entries.isEmpty)
    }

    @Test("start z gotowym modelem uruchamia mikrofon i przechodzi w recording")
    func startWithModelRecords() async {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()

        await rig.coordinator.start()

        #expect(rig.coordinator.state == .recording)
        #expect(rig.tap.isRunning)
        #expect(rig.log.entries.contains("asr.start"))
        #expect(rig.log.entries.contains("tap.start"))
    }

    @Test("stop zapisuje do schowka PRZED zapisem rekordu")
    func stopWritesClipboardBeforeRecord() async {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "gotowy tekst"

        await rig.coordinator.start()
        await rig.coordinator.stop()

        let entries = rig.log.entries
        let clipboardIndex = entries.firstIndex(of: "clipboard.write")
        let recordIndex = entries.firstIndex(of: "record.save")

        #expect(clipboardIndex != nil)
        #expect(recordIndex != nil)
        #expect(clipboardIndex! < recordIndex!)
    }

    @Test("stop kopiuje finalny tekst i wraca do idle")
    func stopCopiesAndReturnsToIdle() async {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "dzień dobry"

        await rig.coordinator.start()
        await rig.coordinator.stop()

        #expect(rig.clipboard.written == ["dzień dobry"])
        #expect(rig.records.saved.count == 1)
        #expect(rig.records.saved[0].text == "dzień dobry")
        #expect(rig.coordinator.state == .idle)
        #expect(!rig.tap.isRunning)
    }

    @Test("udany stop czyści szkic")
    func successfulStopClearsDraft() async {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "skończone"
        rig.drafts.stored = "zaległy szkic"

        await rig.coordinator.start()
        await rig.coordinator.stop()

        #expect(rig.drafts.stored == nil)
    }

    @Test("stop bez nagrywania nic nie robi")
    func stopWhenIdleIsNoop() async {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()

        await rig.coordinator.stop()

        #expect(rig.log.entries.isEmpty)
        #expect(rig.coordinator.state == .idle)
    }

    @Test("bufory z mikrofonu trafiają do silnika")
    func buffersReachTranscriber() async throws {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.tap.emitBuffer()
        rig.tap.emitBuffer()
        try await Task.sleep(for: .milliseconds(100))

        #expect(rig.asr.streamedBuffers == 2)
    }

    /// Najważniejszy test w tym pliku. Wolny pierwszy bufor przy osobnym `Task`
    /// na każdy bufor daje kolejność [200, 300, 100] — czyli przemieszane audio,
    /// które w apce wygląda jak zła jakość modelu, a nie jak błąd współbieżności.
    @Test("bufory docierają do silnika w kolejności nadejścia")
    func buffersKeepOrder() async throws {
        let rig = Self.makeRig()
        rig.asr.slowFirstBuffer = true
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.tap.emitBuffer(frames: 100)
        rig.tap.emitBuffer(frames: 200)
        rig.tap.emitBuffer(frames: 300)
        try await Task.sleep(for: .milliseconds(300))

        #expect(rig.asr.streamedFrames == [100, 200, 300])
    }

    @Test("poziom z mikrofonu ląduje w stanie")
    func levelIsPublished() async throws {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.tap.emitLevel(0.42)
        try await Task.sleep(for: .milliseconds(50))

        #expect(abs(rig.coordinator.level - 0.42) < 0.001)
    }

    @Test("finalizacja siedzi w zasobie tła: begin przed finish, end po zapisach")
    func stopRunsInsideBackgroundTask() async {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "tekst"

        await rig.coordinator.start()
        await rig.coordinator.stop()

        let entries = rig.log.entries
        let begin = entries.firstIndex(of: "bg.begin")
        let finish = entries.firstIndex(of: "asr.finish")
        let record = entries.firstIndex(of: "record.save")
        let end = entries.firstIndex(of: "bg.end")

        #expect(begin != nil)
        #expect(finish != nil)
        #expect(record != nil)
        #expect(end != nil)
        #expect(begin! < finish!)
        #expect(record! < end!)
        // Zasób tła musi zostać zwrócony dokładnie raz — niezwrócony kończy się
        // ubiciem apki przez watchdoga.
        #expect(rig.background.beginCount == 1)
        #expect(rig.background.endCount == 1)
    }
}
