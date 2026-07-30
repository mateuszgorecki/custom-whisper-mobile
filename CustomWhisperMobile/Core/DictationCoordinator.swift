import AVFoundation
import Foundation
import Observation
import os

/// Diagnostyka ścieżki stopu. Zostaje w kodzie: to jedyna ścieżka, której nie
/// da się obserwować z symulatora ani z testów, a jej cicha awaria objawia się
/// pustym schowkiem — czyli wygląda jak „apka nie działa", bez żadnej wskazówki.
/// Pisze obydwoma kanałami naraz: `os_log` widać w Konsoli i w Xcode, a `print`
/// w `devicectl --console`. Bez tego drugiego diagnostyka ścieżki stopu
/// wymagałaby podpiętego Xcode'a, czyli dokładnie tego, czego przy testowaniu
/// swipe outa nie chcemy mieć na drodze.
struct DictationLog {
    private let logger = Logger(
        subsystem: "com.customwhisper.mobile.CustomWhisperMobile", category: "dictation"
    )

    func notice(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        print("[DICTATION] \(message)")
    }

    func error(_ message: String) {
        logger.error("\(message, privacy: .public)")
        print("[DICTATION][BLAD] \(message)")
    }
}

let dictationLog = DictationLog()

/// Jedyny właściciel stanu dyktowania. Skleja mikrofon, silnik ASR, schowek i
/// magazyny — sam nie wie nic o AVFoundation ani o FluidAudio.
@Observable
@MainActor
final class DictationCoordinator {

    private(set) var state: DictationState = .modelUnavailable(needsDownload: true)
    private(set) var confirmedText = ""
    private(set) var volatileText = ""
    private(set) var level: Float = 0

    /// Podgląd, nie źródło prawdy: FluidAudio nadpisuje hipotezę kolejnym
    /// oknem, więc ten tekst może gubić fragmenty. Wynikiem jest `finish()`.
    var displayText: String { Self.joined(confirmedText, volatileText) }

    private let tap: AudioTapping
    private let transcriber: Transcribing
    private let clipboard: ClipboardWriting
    private let drafts: DraftStoring
    private let records: RecordStoring
    private let background: BackgroundActivityGranting
    private let now: () -> Date

    private var updatePump: Task<Void, Never>?
    private var audioPump: Task<Void, Never>?
    private var audioContinuation: AsyncStream<AVAudioPCMBuffer>.Continuation?
    private var startedAt: Date?

    /// Przekazane z synchronicznego prologu do asynchronicznej reszty stopu.
    private var pendingSnapshot = ""
    private var pendingDuration: TimeInterval = 0

    init(
        tap: AudioTapping,
        transcriber: Transcribing,
        clipboard: ClipboardWriting,
        drafts: DraftStoring,
        records: RecordStoring,
        background: BackgroundActivityGranting,
        now: @escaping () -> Date = Date.init
    ) {
        self.tap = tap
        self.transcriber = transcriber
        self.clipboard = clipboard
        self.drafts = drafts
        self.records = records
        self.background = background
        self.now = now
    }

    // MARK: - Gotowość modelu

    /// Przepuszcza każdy stan poza trwającym dyktowaniem — **także `.error`**.
    /// Gdyby przepuszczała tylko `.modelUnavailable`, jedna przelotna awaria
    /// mikrofonu zamykałaby apkę w `.error` do restartu: `toggle()` w tym stanie
    /// nic nie robi, a nic innego z niego nie wyprowadza.
    func markModelReady() {
        switch state {
        case .recording, .finalizing: return
        default: state = .idle
        }
    }

    /// Postęp pobierania albo wczytywania modelu. Bez tego `.preparingModel`
    /// nigdy nie występuje, a użytkownik patrzy na przycisk „Pobierz model"
    /// przez całe 600 MB i stuka w niego kolejne razy.
    func markPreparing(progress: Double) {
        switch state {
        case .recording, .finalizing: return
        default: state = .preparingModel(min(max(progress, 0), 1))
        }
    }

    func markModelUnavailable(needsDownload: Bool) {
        switch state {
        case .recording, .finalizing: return
        default: state = .modelUnavailable(needsDownload: needsDownload)
        }
    }

    /// Błąd spoza cyklu dyktowania (np. pobieranie modelu). Nie przerywa
    /// trwającego nagrania.
    func markError(_ message: String) {
        switch state {
        case .recording, .finalizing: return
        default: state = .error(message)
        }
    }

    // MARK: - Cykl dyktowania

    func start() async {
        guard state == .idle else { return }

        confirmedText = ""
        volatileText = ""
        level = 0

        do {
            try await transcriber.start()
        } catch {
            state = .error(error.localizedDescription)
            return
        }

        // Jeden uporządkowany kanał audio. Osobny `Task` na każdy bufor nie
        // gwarantuje kolejności dotarcia do aktora ASR, a przemieszane audio
        // wygląda potem jak zła jakość modelu.
        //
        // `.unbounded` jest wyborem, nie przeoczeniem: gubienie buforów psuje
        // transkrypcję w sposób niewidoczny. Ceną jest rosnąca kolejka, gdy
        // silnik nie wyrabia w czasie rzeczywistym — dokładnie to mierzy
        // bramka z fazy 0, i dlatego jej werdykt jest wiążący.
        let (buffers, continuation) = AsyncStream<AVAudioPCMBuffer>.makeStream(
            bufferingPolicy: .unbounded
        )
        audioContinuation = continuation
        let engine = transcriber
        audioPump = Task {
            for await buffer in buffers {
                await engine.stream(buffer)
            }
        }

        do {
            try tap.start(
                onBuffer: { buffer in continuation.yield(buffer) },
                onLevel: { [weak self] value in
                    Task { @MainActor in self?.level = value }
                }
            )
        } catch {
            continuation.finish()
            audioContinuation = nil
            audioPump?.cancel()
            audioPump = nil
            // Silnik już wstartował: bez anulowania zostaje w pamięci razem
            // z wczytanym modelem, a kolejny start tworzy drugi.
            await transcriber.cancel()
            state = .error(error.localizedDescription)
            return
        }

        startedAt = now()
        state = .recording
        pumpUpdates()
    }

    /// Wrzuca bieżący tekst do schowka **nie zmieniając stanu** — nagrywanie
    /// leci dalej.
    ///
    /// Wołane przy `scenePhase == .inactive`, czyli w ostatnim momencie, w
    /// którym iOS jeszcze pozwala pisać do `UIPasteboard`. Pomiar na iPhonie 15
    /// (iOS 26.5.2) pokazał, że zapis wykonany już w `.background` jest
    /// odrzucany — `PBErrorDomain Code=11` — i to niezależnie od posiadania
    /// zasobu tła. Bez tego haka cała ścieżka „swipe = wklej" nie działa.
    ///
    /// Skutek uboczny przyjęty świadomie: `.inactive` przychodzi też przy
    /// otwarciu Centrum sterowania czy banerze powiadomienia, więc schowek
    /// bywa nadpisywany bez wyjścia z apki. To cena za jedyną działającą wersję
    /// głównej ścieżki.
    func snapshotToClipboard() {
        guard state == .recording else { return }
        let snapshot = displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !snapshot.isEmpty else { return }
        clipboard.write(snapshot)
        drafts.save(snapshot)
        dictationLog.notice("migawka na .inactive: \(snapshot.count) znakow")
    }

    /// **Synchroniczny** prolog finalizacji: zatrzymuje mikrofon, bierze zasób
    /// tła i wrzuca migawkę tekstu do schowka.
    ///
    /// Musi być synchroniczny i musi dać się zawołać **wprost** z obsługi
    /// `scenePhase == .background`, bez opakowania w `Task`. Ciało `Task` nie
    /// zaczyna się wykonywać w tej samej turze pętli zdarzeń, a iOS potrafi
    /// zawiesić proces zaraz po zejściu z pierwszego planu — wtedy nie wykona
    /// się ani zasób tła, ani zapis do schowka, i użytkownik po swipe oucie
    /// wraca do docelowej apki z pustym schowkiem. Dokładnie ten błąd
    /// zaobserwowano na iPhonie 15.
    ///
    /// Idempotentny: powtórne wywołanie w stanie `.finalizing` nic nie robi.
    func beginFinalization() {
        guard state == .recording else {
            dictationLog.notice("prolog: pomijam, stan = \(String(describing: self.state))")
            return
        }
        dictationLog.notice("prolog: start")
        state = .finalizing

        // Zasób tła MUSI zostać wzięty tutaj — po powrocie z tej metody proces
        // może zostać zawieszony w dowolnym momencie.
        background.begin("finalizacja dyktowania")

        tap.stop()
        // Tap nie zeruje poziomu przy zatrzymaniu — wskaźnik zostałby zawieszony
        // na ostatniej wartości.
        level = 0
        audioContinuation?.finish()
        audioContinuation = nil
        updatePump?.cancel()
        updatePump = nil

        // Migawka, PÓKI jesteśmy na pierwszym planie. Faza 0 na iOS 26.5.2
        // pokazała, że zapis z tła działa (Z-TLA-OK), więc pełny wynik i tak
        // dojedzie — ale ta migawka zostaje, bo kosztuje nic, a ratuje trzy
        // przypadki: wygaśnięcie zasobu tła w środku `finish()`, presję
        // pamięci (zapisz cokolwiek ZANIM ruszy inferencja podnosząca zużycie
        // pamięci) oraz zawieszenie procesu tuż po zejściu w tło.
        let snapshot = displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !snapshot.isEmpty {
            clipboard.write(snapshot)
            drafts.save(snapshot)
        }
        pendingSnapshot = snapshot
        dictationLog.notice("prolog: migawka \(snapshot.count) znakow, zasob tla wziety")

        pendingDuration = startedAt.map { now().timeIntervalSince($0) } ?? 0
        startedAt = nil
    }

    func stop() async {
        // Przycisk stopu i Back Tap wchodzą tędy: prolog jeszcze się nie
        // wykonał. Przy swipe oucie wykonał się już synchronicznie i to
        // wywołanie jest wtedy pustym przebiegiem.
        beginFinalization()
        guard state == .finalizing else { return }

        let snapshot = pendingSnapshot
        let duration = pendingDuration

        dictationLog.notice("stop: wchodze w finish()")
        let text: String
        do {
            text = try await transcriber.finish()
            dictationLog.notice("stop: finish() zwrocil \(text.count) znakow")
        } catch {
            dictationLog.error("stop: finish() rzucil \(error.localizedDescription)")
            await transcriber.cancel()
            audioPump = nil
            background.end()
            // Szkic zostaje: to jedyny ślad po tym dyktowaniu.
            state = .error(error.localizedDescription)
            return
        }
        audioPump = nil

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Pusty wynik nie nadpisuje schowka i nie zaśmieca historii.
        guard !trimmed.isEmpty else {
            if snapshot.isEmpty { drafts.clear() }
            background.end()
            state = .idle
            return
        }

        // Kolejność jest częścią kontraktu: schowek przed trwałym zapisem.
        dictationLog.notice("stop: zapisuje do schowka \(trimmed.count) znakow")
        clipboard.write(trimmed)
        records.save(text: trimmed, audioDuration: duration)
        drafts.clear()

        confirmedText = trimmed
        volatileText = ""
        background.end()
        state = .idle
    }

    /// Jedno wejście dla przycisku i dla Back Tapa: gdy nagrywamy — zatrzymaj,
    /// gdy bezczynni — zacznij. Back Tap w trakcie nagrywania to najbardziej
    /// naturalny odruch przy telefonie leżącym ekranem w dół.
    func toggle() async {
        switch state {
        case .idle:      await start()
        case .recording: await stop()
        default:         break
        }
    }

    /// iOS sygnalizuje presję pamięci. Trwające nagranie jest cenniejsze niż
    /// wczytany model, więc najpierw ratujemy tekst (`stop()` robi migawkę do
    /// schowka i szkicu, zanim ruszy inferencję), a potem oddajemy pamięć.
    ///
    /// Zejście do `.modelUnavailable` jest częścią odpowiedzi na ostrzeżenie:
    /// samo dokończenie nagrania nie zwalnia ani bajtu, a `App` wyładowuje
    /// model dopiero, gdy widzi ten stan.
    func handleMemoryPressure() async {
        switch state {
        case .recording:
            await stop()
            if state == .idle {
                state = .modelUnavailable(needsDownload: false)
            }
        case .idle:
            state = .modelUnavailable(needsDownload: false)
        default:
            break
        }
    }

    // MARK: - Prywatne

    private func pumpUpdates() {
        updatePump = Task { [weak self] in
            guard let self else { return }
            for await update in await self.transcriber.updates {
                if Task.isCancelled { return }
                self.apply(update)
            }
        }
    }

    private func apply(_ update: TranscriptUpdate) {
        let fragment = update.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fragment.isEmpty else { return }

        if update.isConfirmed {
            // FluidAudio wysyła tekst TYLKO bieżącego okna i sam skleja
            // fragmenty spacją. Bez tego samego po naszej stronie wyrazy z
            // granicy okien zlepiają się w jedno słowo.
            confirmedText = Self.joined(confirmedText, fragment)
            volatileText = ""
            drafts.save(confirmedText)
        } else {
            volatileText = fragment
        }
    }

    private static func joined(_ head: String, _ tail: String) -> String {
        guard !head.isEmpty else { return tail }
        guard !tail.isEmpty else { return head }
        return head + " " + tail
    }
}
