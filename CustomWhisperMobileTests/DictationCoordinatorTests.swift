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

@MainActor
@Suite("DictationCoordinator — strumień tekstu")
struct DictationCoordinatorStreamTests {

    /// Odczekaj, aż pompa update'ów przetworzy wypchnięte zdarzenia.
    private func settle() async throws {
        try await Task.sleep(for: .milliseconds(80))
    }

    @Test("update volatile podmienia bufor tymczasowy")
    func volatileReplaces() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.asr.emit("dzień", confirmed: false)
        try await settle()
        #expect(rig.coordinator.volatileText == "dzień")

        rig.asr.emit("dzień dobry", confirmed: false)
        try await settle()
        #expect(rig.coordinator.volatileText == "dzień dobry")
        #expect(rig.coordinator.confirmedText == "")
    }

    @Test("update confirmed dokleja i czyści bufor tymczasowy")
    func confirmedAppendsAndClearsVolatile() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.asr.emit("dzień dob", confirmed: false)
        try await settle()
        rig.asr.emit("Dzień dobry. ", confirmed: true)
        try await settle()

        // Fragment jest obcinany z białych znaków — sklejaniem zajmuje się
        // koordynator, nie przypadkowe spacje z silnika.
        #expect(rig.coordinator.confirmedText == "Dzień dobry.")
        #expect(rig.coordinator.volatileText == "")
    }

    @Test("kolejne fragmenty rozdziela spacja, nie zlepiają się w jedno słowo")
    func confirmedFragmentsAreSeparated() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        // Tak wyglądają dwa kolejne okna FluidAudio: każde niesie tekst tylko
        // swojego okna, bez wiodącej spacji.
        rig.asr.emit("mówię do telefonu", confirmed: true)
        try await settle()
        rig.asr.emit("i widzę tekst", confirmed: true)
        try await settle()

        #expect(rig.coordinator.confirmedText == "mówię do telefonu i widzę tekst")
    }

    @Test("kolejne confirmed narastają")
    func confirmedAccumulates() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.asr.emit("Pierwsze zdanie. ", confirmed: true)
        try await settle()
        rig.asr.emit("Drugie zdanie.", confirmed: true)
        try await settle()

        #expect(rig.coordinator.confirmedText == "Pierwsze zdanie. Drugie zdanie.")
    }

    @Test("displayText skleja potwierdzone i tymczasowe")
    func displayTextJoins() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.asr.emit("Potwierdzone. ", confirmed: true)
        try await settle()
        rig.asr.emit("tymczasowe", confirmed: false)
        try await settle()

        #expect(rig.coordinator.displayText == "Potwierdzone. tymczasowe")
    }

    @Test("każdy potwierdzony fragment zrzuca szkic")
    func confirmedSavesDraft() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.asr.emit("Pierwsze. ", confirmed: true)
        try await settle()
        #expect(rig.drafts.stored == "Pierwsze.")

        rig.asr.emit("Drugie.", confirmed: true)
        try await settle()
        #expect(rig.drafts.stored == "Pierwsze. Drugie.")
    }

    @Test("update tymczasowy NIE zrzuca szkicu")
    func volatileDoesNotSaveDraft() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.asr.emit("niepewne", confirmed: false)
        try await settle()

        #expect(rig.drafts.stored == nil)
    }

    @Test("nowy start czyści tekst z poprzedniego dyktowania")
    func startResetsText() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "stare"

        await rig.coordinator.start()
        rig.asr.emit("stare. ", confirmed: true)
        try await settle()
        await rig.coordinator.stop()

        await rig.coordinator.start()

        #expect(rig.coordinator.confirmedText == "")
        #expect(rig.coordinator.volatileText == "")
    }
}

@MainActor
@Suite("DictationCoordinator — przypadki brzegowe")
struct DictationCoordinatorEdgeTests {

    struct DummyError: Error, LocalizedError {
        var errorDescription: String? { "silnik padł" }
    }

    @Test("pusty wynik nie nadpisuje schowka ani historii")
    func emptyResultWritesNothing() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = ""

        await rig.coordinator.start()
        await rig.coordinator.stop()

        #expect(rig.clipboard.written.isEmpty)
        #expect(rig.records.saved.isEmpty)
        #expect(rig.coordinator.state == .idle)
    }

    @Test("wynik z samych białych znaków też jest pusty")
    func whitespaceResultWritesNothing() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "   \n  "

        await rig.coordinator.start()
        await rig.coordinator.stop()

        #expect(rig.clipboard.written.isEmpty)
        #expect(rig.records.saved.isEmpty)
    }

    @Test("toggle podczas nagrywania zatrzymuje, nie restartuje")
    func toggleWhileRecordingStops() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "tekst"

        await rig.coordinator.toggle()
        #expect(rig.coordinator.state == .recording)

        await rig.coordinator.toggle()
        #expect(rig.coordinator.state == .idle)
        #expect(rig.clipboard.written == ["tekst"])
        #expect(rig.log.entries.filter { $0 == "tap.start" }.count == 1)
    }

    @Test("toggle bez modelu nic nie robi")
    func toggleWithoutModelIsNoop() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        await rig.coordinator.toggle()
        #expect(rig.coordinator.state == .modelUnavailable(needsDownload: true))
        #expect(rig.log.entries.isEmpty)
    }

    @Test("ostrzeżenie o pamięci podczas nagrywania finalizuje i zwalnia model")
    func memoryPressureWhileRecordingFinalizes() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "uratowane"

        await rig.coordinator.start()
        await rig.coordinator.handleMemoryPressure()

        #expect(rig.clipboard.written.last == "uratowane")
        // Samo dokończenie nagrania nie odpowiada na ostrzeżenie o pamięci —
        // bez wyładowania modelu jetsam przychodzi tak samo.
        #expect(rig.coordinator.state == .modelUnavailable(needsDownload: false))
    }

    @Test("presja pamięci najpierw ratuje tekst, potem uruchamia inferencję")
    func memoryPressureWritesSnapshotBeforeFinish() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "pełny wynik"

        await rig.coordinator.start()
        rig.asr.emit("kawałek tekstu", confirmed: true)
        try await Task.sleep(for: .milliseconds(80))
        await rig.coordinator.handleMemoryPressure()

        let entries = rig.log.entries
        let firstClipboard = entries.firstIndex(of: "clipboard.write")
        let finish = entries.firstIndex(of: "asr.finish")

        #expect(firstClipboard != nil)
        #expect(finish != nil)
        #expect(firstClipboard! < finish!)
        #expect(rig.clipboard.written.first == "kawałek tekstu")
        #expect(rig.clipboard.written.last == "pełny wynik")
    }

    @Test("markModelReady wyprowadza ze stanu błędu")
    func errorClearedByMarkModelReady() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finishError = DummyError()

        await rig.coordinator.start()
        await rig.coordinator.stop()
        #expect(rig.coordinator.state == .error("silnik padł"))

        rig.coordinator.markModelReady()
        #expect(rig.coordinator.state == .idle)

        // I po odzyskaniu da się znowu nagrywać — inaczej błąd byłby ślepą uliczką.
        rig.asr.finishError = nil
        rig.asr.finalText = "znowu działa"
        await rig.coordinator.toggle()
        #expect(rig.coordinator.state == .recording)
    }

    @Test("ostrzeżenie o pamięci w bezczynności wyładowuje model bez pobierania")
    func memoryPressureWhileIdleUnloadsModel() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()

        await rig.coordinator.handleMemoryPressure()

        #expect(rig.coordinator.state == .modelUnavailable(needsDownload: false))
    }

    @Test("błąd startu mikrofonu anuluje wystartowany silnik")
    func transcriberStartFailure() async {
        let log = CallLog()
        let tap = FakeTap(log: log)
        tap.startError = DummyError()
        let asr = FakeTranscriber(log: log)
        let coordinator = DictationCoordinator(
            tap: tap, transcriber: asr, clipboard: FakeClipboard(log: log),
            drafts: FakeDraftStore(log: log), records: FakeRecordStore(log: log),
            background: FakeBackgroundActivity(log: log)
        )
        coordinator.markModelReady()

        await coordinator.start()

        #expect(coordinator.state == .error("silnik padł"))
        #expect(!tap.isRunning)
        // Silnik zdążył wstartować przed awarią mikrofonu — musi zostać
        // anulowany, inaczej zostaje w pamięci z wczytanym modelem.
        #expect(log.entries.contains("asr.cancel"))
    }

    @Test("błąd finalizacji ląduje w stanie błędu i zachowuje szkic")
    func finishFailure() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finishError = DummyError()

        await rig.coordinator.start()
        rig.asr.emit("to co udało się zebrać", confirmed: true)
        try? await Task.sleep(for: .milliseconds(80))
        await rig.coordinator.stop()

        #expect(rig.coordinator.state == .error("silnik padł"))
        // Migawka poszła do schowka i szkicu, bo to jedyny ślad po nagraniu.
        #expect(rig.clipboard.written == ["to co udało się zebrać"])
        #expect(rig.drafts.stored == "to co udało się zebrać")
        #expect(rig.log.entries.contains("asr.cancel"))
        #expect(rig.background.endCount == 1)
    }

    /// Regresja błędu z iPhone'a 15: po swipe oucie schowek zostawał pusty.
    /// Prolog finalizacji siedział wewnątrz `async stop()`, wołanego jako
    /// `Task { await … }` — a ciało `Task` nie rusza w tej samej turze pętli
    /// zdarzeń, więc iOS zawieszał proces przed zapisem do schowka.
    ///
    /// Test celowo NIE zawiera `await` między akcją a asercjami: sprawdza, że
    /// wszystko krytyczne dzieje się synchronicznie.
    @Test("beginFinalization zapisuje schowek i bierze zasób tła bez żadnego await")
    func backgroundPrologueIsSynchronous() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()
        rig.asr.emit("tekst przed swipe", confirmed: true)
        try? await Task.sleep(for: .milliseconds(80))

        // Odpowiednik scenePhase == .background. Ani jednego `await` dalej.
        rig.coordinator.beginFinalization()

        #expect(rig.clipboard.written == ["tekst przed swipe"])
        #expect(rig.background.beginCount == 1)
        #expect(rig.drafts.stored == "tekst przed swipe")
        #expect(rig.coordinator.state == .finalizing)
        #expect(!rig.tap.isRunning)
    }

    @Test("prolog i stop nie dublują zasobu tła ani nie gubią wyniku")
    func prologueThenStopIsNotDoubled() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "pełny tekst"

        await rig.coordinator.start()
        rig.coordinator.beginFinalization()
        await rig.coordinator.stop()

        #expect(rig.coordinator.state == .idle)
        #expect(rig.clipboard.written.last == "pełny tekst")
        #expect(rig.records.saved.count == 1)
        // Niezwrócony albo podwójnie wzięty zasób tła kończy się ubiciem apki.
        #expect(rig.background.beginCount == 1)
        #expect(rig.background.endCount == 1)
    }

    /// Zmierzone na iPhonie 15: zapis do `UIPasteboard` wykonany w
    /// `scenePhase == .background` jest odrzucany (`PBErrorDomain Code=11`),
    /// więc migawka musi lecieć wcześniej — na `.inactive` — i **nie może**
    /// przerywać nagrywania, bo `.inactive` przychodzi też przy Centrum
    /// sterowania.
    @Test("migawka na .inactive kopiuje tekst i nie przerywa nagrywania")
    func inactiveSnapshotKeepsRecording() async throws {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()
        rig.asr.emit("tekst w trakcie", confirmed: true)
        try await Task.sleep(for: .milliseconds(80))

        rig.coordinator.snapshotToClipboard()

        #expect(rig.clipboard.written == ["tekst w trakcie"])
        #expect(rig.coordinator.state == .recording)
        #expect(rig.tap.isRunning)
        #expect(rig.background.beginCount == 0)
    }

    @Test("migawka bez tekstu nie nadpisuje schowka")
    func inactiveSnapshotIgnoresEmptyText() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.coordinator.snapshotToClipboard()

        #expect(rig.clipboard.written.isEmpty)
    }

    @Test("migawka poza nagrywaniem nic nie robi")
    func inactiveSnapshotOnlyWhileRecording() {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()

        rig.coordinator.snapshotToClipboard()

        #expect(rig.clipboard.written.isEmpty)
    }

    @Test("czas trwania rekordu liczony z zegara wstrzykniętego")
    func durationUsesInjectedClock() async {
        let log = CallLog()
        var ticks = [
            Date(timeIntervalSince1970: 100),
            Date(timeIntervalSince1970: 142)
        ]
        let records = FakeRecordStore(log: log)
        let asr = FakeTranscriber(log: log)
        asr.finalText = "coś"
        let coordinator = DictationCoordinator(
            tap: FakeTap(log: log), transcriber: asr,
            clipboard: FakeClipboard(log: log), drafts: FakeDraftStore(log: log),
            records: records, background: FakeBackgroundActivity(log: log),
            now: { ticks.isEmpty ? Date() : ticks.removeFirst() }
        )
        coordinator.markModelReady()

        await coordinator.start()
        await coordinator.stop()

        #expect(records.saved.count == 1)
        #expect(abs(records.saved[0].duration - 42) < 0.001)
    }
}
