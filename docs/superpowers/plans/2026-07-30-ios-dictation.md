# CustomWhisper Mobile — plan implementacji

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Apka iOS do dyktowania po polsku w pełni lokalnie — Back Tap uruchamia nagrywanie, tekst pojawia się na żywo, po zatrzymaniu ląduje w schowku i historii.

**Architecture:** Jeden `DictationCoordinator` (`@Observable`, `@MainActor`) posiada cały stan i skleja cztery współpracowniki ukryte za protokołami: mikrofon, transkrybent, schowek, magazyny. Wszystko poza adapterami jest testowane jednostkowo bez sprzętu. Nagrywanie działa wyłącznie na pierwszym planie; wyjście z apki finalizuje transkrypcję.

**Tech Stack:** Swift 5.9, SwiftUI, SwiftData, XcodeGen, FluidAudio 0.7.9 (Parakeet TDT v3, CoreML/ANE), Swift Testing, App Intents.

## Global Constraints

- **Deployment target: iOS 17.0.** Wymuszone przez FluidAudio (iOS 17+), `@Observable` i SwiftData.
- **FluidAudio przypięty na `exactVersion: "0.7.9"`.** Nigdy `from:`. Nowsze wydania mają osobny `SlidingWindowAsrManager` o niepotwierdzonej obsłudze v3.
- **Wyłącznie model Parakeet v3** (`AsrModelVersion.v3`). v2 jest angielski, projekt jest polski.
- **Zero sieci poza jednorazowym pobraniem modelu.** Żadnej telemetrii, żadnych wywołań API.
- **Bez keyboard extension** i bez `UIBackgroundModes`. Nagrywanie tylko na pierwszym planie.
- **Teksty UI po polsku.**
- **Domyślna konfiguracja CoreML z FluidAudio zostaje nietknięta** — pinuje komponenty na `.cpuAndNeuralEngine`, co jest celowo dobrane pod iOS.
- **Bundle ID:** `com.customwhisper.mobile.CustomWhisperMobile`.
- **Audio płynie jednym uporządkowanym kanałem.** Bufor z `installTap` jest kopiowany w bloku tapa, a do silnika trafia przez `AsyncStream` z **jednym** konsumentem. Nigdy `Task { await transcriber.stream(...) }` per bufor — kolejność dotarcia do aktora nie jest gwarantowana.
- **Schowek dostaje migawkę przed zejściem z pierwszego planu**, a pełny wynik nadpisuje ją najlepszym staraniem. Dostęp do `UIPasteboard` z tła nie jest gwarantowany.
- **Każda finalizacja siedzi w zasobie tła** (`beginBackgroundTask`), wstrzykniętym protokołem, żeby kolejność kroków dała się przetestować bez UIKit.
- **`displayText` to podgląd, nie źródło prawdy.** Źródłem prawdy jest wynik `finish()`.
- Każde zadanie kończy się commitem. Wiadomości commitów po polsku, tryb rozkazujący.

---

## Walidacja inwersją — rejestr znalezisk

Plan przeszedł inwersję Mungera: „jak zagwarantować, że ta apka zawiedzie?".
Każda odpowiedź została sprawdzona w źródłach (kod FluidAudio 0.7.9,
dokumentacja Apple), nie w pamięci. Tabela mówi, gdzie w planie siedzi
rozbrojenie — jeśli realizujesz zadanie z prawej kolumny, to jest powód, dla
którego wygląda tak, a nie „prościej".

| # | Jak zagwarantować porażkę | Rozbrojenie |
|---|---|---|
| 1 | Uwierzyć, że tekst pojawia się co ~1 s. W 0.7.9 pierwsze okno wymaga 13 s audio, a `hypothesisChunkSeconds` jest martwym polem — dyktowanie 10-sekundowe pokazuje pusty ekran i wygląda na zepsute | Zadanie 1 (pomiar trzech wartości `chunkSeconds`), 10 (stała), 13 (ekran żyje od pierwszej sekundy) |
| 2 | Podawać bufory audio osobnymi `Task`ami i nie kopiować bufora z tapa → przemieszane audio udające złą jakość modelu | Zadanie 3 (kontrakt), 5 (kanał), 11 (kopia) |
| 3 | Finalizować po swipe'cie bez zasobu tła → proces zawieszony w środku `finish()` | Zadanie 3, 5, 15 |
| 4 | Liczyć na zapis do schowka z tła → użytkownik wkleja stare śmieci | Zadanie 1 (pomiar), 5 (migawka dwufazowa) |
| 5 | Zostawić `.error` bez wyjścia → jedna przelotna awaria blokuje apkę do restartu | Zadanie 7 |
| 6 | Nigdy nie wchodzić w `.preparingModel` → 600 MB leci bez paska postępu, a każde stuknięcie startuje kolejne pobranie | Zadanie 10, 13 |
| 7 | Pobierać model przez komórkę i bez sprawdzenia miejsca na dysku | Zadanie 10 |
| 8 | Zostawić 600 MB modelu w backupie iCloud | Zadanie 10 |
| 9 | Oprzeć jedyne wejście do apki na niesprawdzonym założeniu o liście Back Tapa | Zadanie 15, 18 |
| 10 | Zignorować Back Tap przy apce już na pierwszym planie → nic teraz, niespodziewane nagranie potem | Zadanie 15 |
| 11 | Na presję pamięci najpierw odpalić inferencję (czyli zużyć **więcej** pamięci), potem ratować tekst | Zadanie 7, 16 |
| 12 | Reagować na `.newDeviceAvailable` → sesja ubija świeżo zaczęte nagranie | Zadanie 16 |
| 13 | Kleić fragmenty bez spacji i traktować podgląd jak wynik | Zadanie 5, 6 |
| 14 | Wygenerować projekt bez schematu i bez zespołu podpisu → `xcodebuild test` nie odpala testów, a każde `xcodegen generate` psuje podpisywanie | Zadanie 2 |

---

## Struktura plików

```
customWhisperMobile/
  project.yml                              # źródło prawdy dla XcodeGen
  CustomWhisperMobile/
    App.swift                              # entry, kontener SwiftData, scenePhase
    Info.plist                             # NSMicrophoneUsageDescription
    Core/
      DictationState.swift                 # enum stanu
      TranscriptUpdate.swift               # własny typ update'u (nie z FluidAudio)
      Contracts.swift                      # 6 protokołów współpracowników
      DictationCoordinator.swift           # cała logika przejść
      AppConstants.swift                   # stałe z pomiaru fazy 0
      DownloadPolicy.swift                 # czysta decyzja: wolno pobierać czy nie
    Services/
      Clipboard.swift                      # UIPasteboard
      DraftStore.swift                     # UserDefaults
      RecordStore.swift                    # SwiftData
      ModelStore.swift                     # pobranie + wczytanie AsrModels
      BackgroundActivity.swift             # beginBackgroundTask za protokołem
      MicrophoneTap.swift                  # AVAudioSession + AVAudioEngine
      StreamingTranscriber.swift           # opakowanie StreamingAsrManager
      AudioSessionObserver.swift           # przerwania + zmiana route'u
    Models/
      TranscriptionRecord.swift            # @Model SwiftData
    Intents/
      StartDictationIntent.swift           # App Intent + AppShortcutsProvider
      PendingDictationRequest.swift        # flaga między intentem a scenePhase
    Views/
      DictationView.swift                  # ekran główny
      ModelGateView.swift                  # pobieranie / wczytywanie modelu
      HistoryView.swift                    # lista + szukaj + kopiuj + usuń
  CustomWhisperMobileTests/
    Fakes.swift                            # atrapy + CallLog
    DictationStateTests.swift
    DictationCoordinatorTests.swift
    DraftStoreTests.swift
    DownloadPolicyTests.swift
    TranscriptionRecordTests.swift
  docs/superpowers/
    specs/2026-07-30-ios-dictation-design.md
    plans/2026-07-30-ios-dictation.md
    measurements/faza-0-spike.md           # wynik zadania 1
```

**Uwaga o frameworku testowym:** projekt macOS używa XCTest. Tutaj świadomie wchodzi **Swift Testing** — testujemy `AsyncStream`, aktory i kod `@MainActor`, gdzie `XCTestExpectation` jest wyraźnie bardziej uciążliwy niż `await confirmation`. Swift Testing jest w Xcode 16+ bez dodatkowych zależności.

---

## Faza 0 — bramka decyzyjna

### Task 1: Spike pomiarowy — czy A16 wyrabia ze streamingiem

Zadanie kończy się **decyzją**, nie kodem produkcyjnym. Kod spike'a jest jednorazowy i nie wchodzi do apki.

**Files:**
- Create: `spike/StreamingSpike/` (jednorazowy projekt Xcode, poza głównym targetem)
- Create: `docs/superpowers/measurements/faza-0-spike.md`

**Interfaces:**
- Consumes: nic
- Produces: `docs/superpowers/measurements/faza-0-spike.md` z pomiarami (peak RAM w MB, opóźnienie ponad czas rzeczywisty, opóźnienie pierwszego tekstu dla trzech wartości `chunkSeconds`, czas `finish()` po ostatnim buforze, rozmiar modelu na dysku w bajtach, wynik testu schowka w tle) oraz werdyktem `STREAMING` albo `BATCH`. Zadanie 10 czyta z niego stałe `AppConstants.expectedModelBytes` i `AppConstants.streamingChunkSeconds`.

**Dlaczego ten spike mierzy więcej, niż pierwotnie zakładał plan:** w 0.7.9
`StreamingAsrManager` odpala okno dopiero po uzbieraniu
`chunkSeconds + rightContextSeconds` audio (w `.streaming`: 11 + 2 = 13 s), a
`hypothesisChunkSeconds` nie jest używane w żadnej ścieżce przetwarzania
(`StreamingAsrManager.swift:224–260, 299–360`). Obiecany „tekst na żywo co
sekundę" nie istnieje — trzeba zmierzyć, jaki `chunkSeconds` daje znośne
opóźnienie pierwszego tekstu przy akceptowalnej jakości, bo to pokrętło, nie
stała. Drugi dodatek to test schowka w tle: cała główna ścieżka apki („swipe =
stop = kopiuj") zależy od zapisu do `UIPasteboard` po zejściu z pierwszego
planu, czego iOS nie gwarantuje.

- [ ] **Step 1: Utwórz jednorazowy projekt spike'a**

W Xcode: File → New → Project → iOS App, nazwa `StreamingSpike`, interfejs SwiftUI, zapisz w `/Users/mateusz/Desktop/Projects/playground/customWhisperMobile/spike/`.

Ustaw deployment target na iOS 17.0. Dodaj pakiet: File → Add Package Dependencies → `https://github.com/FluidInference/FluidAudio.git`, reguła **Exact Version 0.7.9**.

W Signing & Capabilities wybierz swój zespół deweloperski i podepnij iPhone'a 15 kablem.

- [ ] **Step 2: Wrzuć próbkę audio do bundle'a**

Nagraj na Macu ~60 s ciągłego mówienia po polsku (Voice Memos), wyeksportuj i przekonwertuj:

```bash
ffmpeg -i probka.m4a -ar 16000 -ac 1 -c:a pcm_s16le /Users/mateusz/Desktop/Projects/playground/customWhisperMobile/spike/probka-pl.wav
```

Przeciągnij `probka-pl.wav` do projektu Xcode z zaznaczonym „Copy items if needed" i „Add to target: StreamingSpike".

- [ ] **Step 3: Napisz kod pomiarowy**

Kod przepuszcza to samo nagranie przez trzy konfiguracje (`chunkSeconds` 11, 5
i 3) i notuje, kiedy przyszedł **pierwszy** update oraz ile trwało `finish()`
po ostatnim buforze — to drugie jest budżetem okna finalizacji po swipe'cie.

Zastąp zawartość `ContentView.swift`:

```swift
import SwiftUI
import AVFoundation
import FluidAudio

/// Jeden wariant pomiaru.
struct Measurement {
    let chunkSeconds: Double
    var firstUpdateAfter: Double = -1
    var updateCount = 0
    var confirmedCount = 0
    var joinedChunks = ""
    var finalText = ""
    var wallSeconds: Double = 0
    var finishSeconds: Double = 0
    var peakMB: Double = 0
}

func memoryFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
        MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size
    )
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
        }
    }
    guard result == KERN_SUCCESS else { return -1 }
    return Double(info.phys_footprint) / 1024 / 1024
}

func directorySizeBytes(_ url: URL) -> Int64 {
    guard let e = FileManager.default.enumerator(
        at: url, includingPropertiesForKeys: [.fileSizeKey]
    ) else { return 0 }
    var total: Int64 = 0
    for case let f as URL in e {
        total += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
    return total
}

struct ContentView: View {
    @State private var log = "Naciśnij Start"
    @State private var clipboardProbeArmed = false

    var body: some View {
        ScrollView {
            Text(log).font(.system(.caption, design: .monospaced)).padding()
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                Button("Start pomiaru") { Task { await run() } }
                    .buttonStyle(.borderedProminent)
                Button("Uzbrój test schowka w tle") { armClipboardProbe() }
                Button("Pokaż zawartość schowka") {
                    line("SCHOWEK: \(UIPasteboard.general.string ?? "<pusty>")")
                }
            }
            .padding()
        }
    }

    func line(_ s: String) {
        log += "\n\(s)"
        print(s)
    }

    /// Test dokładnie tego, na czym stoi główna ścieżka apki: zapis do schowka
    /// po zejściu z pierwszego planu, wykonany wewnątrz zasobu tła.
    func armClipboardProbe() {
        guard !clipboardProbeArmed else { return }
        clipboardProbeArmed = true
        UIPasteboard.general.string = "PRZED-TLEM"
        line("Schowek ustawiony na PRZED-TLEM. Teraz zrób swipe out i wróć.")

        NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil, queue: .main
        ) { _ in
            let task = UIApplication.shared.beginBackgroundTask(withName: "probe")
            Task {
                // Udawaj finalizację ostatniego okna.
                try? await Task.sleep(for: .seconds(3))
                UIPasteboard.general.string = "Z-TLA-OK"
                let readBack = UIPasteboard.general.string ?? "<nil>"
                print("PROBE: zapisano z tła, odczyt zwrotny = \(readBack)")
                UIApplication.shared.endBackgroundTask(task)
            }
        }
    }

    func run() async {
        do {
            log = "RAM na starcie: \(String(format: "%.0f", memoryFootprintMB())) MB"

            let t0 = Date()
            let models = try await AsrModels.downloadAndLoad(version: .v3)
            line("Model wczytany w \(String(format: "%.1f", Date().timeIntervalSince(t0))) s")
            line("RAM po wczytaniu: \(String(format: "%.0f", memoryFootprintMB())) MB")

            let dir = AsrModels.defaultCacheDirectory(for: .v3)
            line("Rozmiar modelu na dysku: \(directorySizeBytes(dir)) bajtów")

            let url = Bundle.main.url(forResource: "probka-pl", withExtension: "wav")!
            let audioSeconds = Double(try AVAudioFile(forReading: url).length)
                / try AVAudioFile(forReading: url).processingFormat.sampleRate
            line("Audio: \(String(format: "%.1f", audioSeconds)) s")

            for chunk in [11.0, 5.0, 3.0] {
                let m = try await measure(models: models, url: url, chunkSeconds: chunk)
                line("---")
                line("chunkSeconds = \(String(format: "%.0f", m.chunkSeconds))")
                line("  pierwszy update po: \(String(format: "%.1f", m.firstUpdateAfter)) s")
                line("  update'ów: \(m.updateCount) (potwierdzonych: \(m.confirmedCount))")
                line("  zegar: \(String(format: "%.1f", m.wallSeconds)) s / audio \(String(format: "%.1f", audioSeconds)) s")
                line("  ponad czas rzeczywisty: \(String(format: "%.1f", m.wallSeconds - audioSeconds)) s")
                line("  finish() po ostatnim buforze: \(String(format: "%.2f", m.finishSeconds)) s")
                line("  peak RAM: \(String(format: "%.0f", m.peakMB)) MB")
                line("  SKLEJONE FRAGMENTY: \(m.joinedChunks)")
                line("  WYNIK finish(): \(m.finalText)")
            }
        } catch {
            line("BŁĄD: \(error)")
        }
    }

    func measure(
        models: AsrModels, url: URL, chunkSeconds: Double
    ) async throws -> Measurement {
        var result = Measurement(chunkSeconds: chunkSeconds)

        let config = StreamingAsrConfig(
            chunkSeconds: chunkSeconds,
            hypothesisChunkSeconds: 1.0,
            leftContextSeconds: 2.0,
            rightContextSeconds: 2.0,
            // Zrównane z chunkiem, żeby krótsze okna też mogły potwierdzać.
            minContextForConfirmation: min(10.0, chunkSeconds),
            confirmationThreshold: 0.80
        )

        let manager = StreamingAsrManager(config: config)
        // Strumień update'ów pobieramy PRZED start(): każdy dostęp do
        // `transcriptionUpdates` nadpisuje kontynuację w aktorze, a update'y
        // wysłane, gdy jej nie ma, przepadają.
        let updates = await manager.transcriptionUpdates
        try await manager.start(models: models, source: .microphone)

        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let wall = Date()

        let collector = Task { () -> (Double, Int, Int, String) in
            var first = -1.0
            var count = 0
            var confirmed = 0
            var joined = ""
            for await u in updates {
                if first < 0 { first = Date().timeIntervalSince(wall) }
                count += 1
                if u.isConfirmed { confirmed += 1 }
                joined += joined.isEmpty ? u.text : " " + u.text
            }
            return (first, count, confirmed, joined)
        }

        // Karm w tempie rzeczywistym — 0,1 s audio co 0,1 s zegara.
        let frames = AVAudioFrameCount(format.sampleRate * 0.1)
        while file.framePosition < file.length {
            guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)
            else { break }
            try file.read(into: buf, frameCount: frames)
            if buf.frameLength == 0 { break }
            await manager.streamAudio(buf)
            result.peakMB = max(result.peakMB, memoryFootprintMB())
            try await Task.sleep(for: .milliseconds(100))
        }

        let finishStart = Date()
        result.finalText = try await manager.finish()
        result.finishSeconds = Date().timeIntervalSince(finishStart)
        result.wallSeconds = Date().timeIntervalSince(wall)
        result.peakMB = max(result.peakMB, memoryFootprintMB())

        // finish() nie domyka strumienia update'ów — trzeba to zrobić samemu.
        await manager.cancel()
        let (first, count, confirmed, joined) = await collector.value
        result.firstUpdateAfter = first
        result.updateCount = count
        result.confirmedCount = confirmed
        result.joinedChunks = joined
        return result
    }
}
```

Dodaj `import UIKit` na górze pliku — test schowka go potrzebuje.

- [ ] **Step 4: Uruchom pomiar na iPhonie 15**

Zbuduj i uruchom **na fizycznym urządzeniu** (nie symulatorze — nie ma ANE). Pierwsze uruchomienie pobierze ~600 MB, więc bądź na Wi-Fi.

Zapisz z ekranu wszystko, co wypisał: rozmiar modelu, a dla każdej z trzech
konfiguracji opóźnienie pierwszego update'u, liczbę update'ów, czas `finish()`,
peak RAM oraz oba teksty. Porównanie „SKLEJONE FRAGMENTY" z „WYNIK finish()"
mówi, czy sklejanie fragmentów po naszej stronie odtwarza wynik — jeśli
fragmenty są wyraźnie krótsze, to potwierdzenie, że podgląd gubi tekst i
`finish()` musi zostać źródłem prawdy.

- [ ] **Step 5: Wykonaj test schowka w tle**

Stuknij „Uzbrój test schowka w tle", zrób swipe out (od dolnej krawędzi), odczekaj
5 s, wróć do spike'a i stuknij „Pokaż zawartość schowka".

- `Z-TLA-OK` → zapis do schowka z tła działa na tym iOS-ie.
- `PRZED-TLEM` → zapis z tła **nie** działa; migawka przed zejściem z
  pierwszego planu (zadanie 5) jest jedyną rzeczą, która ratuje tę ścieżkę.

Zapisz też, co wypisało `PROBE:` w konsoli Xcode — odczyt zwrotny z tła
pokazuje, czy zapis został odrzucony od razu, czy dopiero nie doleciał.

**Nie zastępuj tego testu obserwacją z Uniwersalnego schowka.** To, że tekst
skopiowany na Macu wkleja się na iPhonie, mówi o Handoffie: zapis robi apka na
Macu na pierwszym planie, a iOS tylko odbiera zawartość. Tutaj pytanie jest
inne — czy **zbackgroundowana apka iOS** może pisać do `UIPasteboard` — i tylko
ten test na nie odpowiada.

- [ ] **Step 6: Zapisz pomiar i podejmij decyzję**

Utwórz `docs/superpowers/measurements/faza-0-spike.md`:

```markdown
# Faza 0 — pomiar na iPhone 15 (A16, 6 GB)

Data: <data>
FluidAudio 0.7.9, Parakeet TDT v3

| Metryka | Wartość |
|---|---|
| RAM na starcie | <X> MB |
| RAM po wczytaniu modelu | <X> MB |
| Czas wczytania modelu | <X> s |
| Rozmiar modelu na dysku | <X> bajtów |
| Zapis do schowka z tła | Z-TLA-OK / PRZED-TLEM |

| chunkSeconds | pierwszy update | update'y (potw.) | ponad czas rzecz. | finish() | peak RAM |
|---|---|---|---|---|---|
| 11 | <X> s | <X> (<X>) | <X> s | <X> s | <X> MB |
| 5 | <X> s | <X> (<X>) | <X> s | <X> s | <X> MB |
| 3 | <X> s | <X> (<X>) | <X> s | <X> s | <X> MB |

## Jakość polskiego

<dla każdej konfiguracji wklej WYNIK finish() i oceń: ile błędów na 20 słów,
czy interpunkcja jest sensowna, czy krótszy chunk wyraźnie psuje tekst>

## Sklejanie fragmentów vs finish()

<czy „SKLEJONE FRAGMENTY" to ten sam tekst co WYNIK finish(), czy krótszy>

## WYBRANE chunkSeconds: <X>
## WERDYKT: STREAMING | BATCH
```

**Kryteria decyzji — zastosuj dosłownie:**

- Peak RAM **< 1500 MB** *i* opóźnienie ponad czas rzeczywisty **< 5 s** na 60 s
  audio → **STREAMING**, realizuj plan bez zmian.
- Peak RAM ≥ 1500 MB **lub** opóźnienie ≥ 5 s → **BATCH**. Zatrzymaj się i zgłoś
  użytkownikowi: zadania 3, 12 i 13 wymagają przeróbki (`Transcribing` bez
  `updates`, `DictationView` bez tekstu na żywo). Reszta planu zostaje.
- Transkrypcja polskiego jest niezdatna do użytku (błędy w ponad ~1 słowie na 5)
  → zatrzymaj się niezależnie od wydajności i zgłoś użytkownikowi; kandydatem
  jest WhisperKit.
- **Wybór `chunkSeconds` — decyzja podjęta z góry: bierzemy najniższą wartość,
  która przechodzi bramki.** Sprawdzaj drabinkę **3 → 5 → 11** i zatrzymaj się
  na pierwszym stopniu, który spełnia jednocześnie:
  - opóźnienie ponad czas rzeczywisty **< 5 s** na 60 s audio,
  - peak RAM **< 1500 MB**,
  - jakość polskiego: nie więcej niż ~1 błąd na 5 słów.

  Krótsze okno kosztuje najwięcej mocy: przy `chunkSeconds = 3` każde okno to
  2 s lewego kontekstu + 3 s właściwe + 2 s prawego, czyli **7 s audio
  przeliczane na każde 3 s postępu** (~2,3× czasu rzeczywistego), wobec 15 s na
  11 s postępu przy domyślnej konfiguracji (~1,4×). Dlatego bramka opóźnienia
  jest tu wiążąca, a nie orientacyjna. Jeśli 3 s ją oblewa — wpisz 5, potem 11,
  i zapisz w pomiarze, który stopień wygrał i dlaczego.

  Jeśli wygra 11 s, `DictationView` musi utrzymać wrażenie życia bez tekstu
  przez pierwsze ~13 s (poziom wejścia, jawna zapowiedź) i tekst zapowiedzi
  wymaga zmiany z „kilku" na „kilkunastu sekund".
- **`finish()` powyżej 25 s** przy wybranej konfiguracji → zatrzymaj się i zgłoś:
  okno tła nie wystarczy na finalizację po swipe'cie, trzeba przeprojektować
  stop (np. finalizacja tylko przyciskiem).

- [ ] **Step 7: Commit**

```bash
cd /Users/mateusz/Desktop/Projects/playground/customWhisperMobile
printf 'spike/\n' >> .gitignore
git add .gitignore docs/superpowers/measurements/faza-0-spike.md
git commit -m "pomiar: spike streamingu Parakeet v3 na iPhone 15"
```

---

## Faza 1 — rdzeń, TDD, zero UI

### Task 2: Szkielet projektu i pierwszy zielony test

**Files:**
- Create: `project.yml`
- Create: `CustomWhisperMobile/Info.plist`
- Create: `CustomWhisperMobile/App.swift`
- Create: `CustomWhisperMobile/Core/DictationState.swift`
- Test: `CustomWhisperMobileTests/DictationStateTests.swift`

**Interfaces:**
- Consumes: nic
- Produces: `DictationState` (enum, `Equatable`) z przypadkami `modelUnavailable(needsDownload: Bool)`, `preparingModel(Double)`, `idle`, `recording`, `finalizing`, `error(String)` oraz właściwościami `isRecording: Bool`, `statusText: String`. Cel testowy `CustomWhisperMobileTests` działający przez `xcodebuild`.

- [ ] **Step 1: Napisz `project.yml`**

Trzy rzeczy w tym pliku istnieją, bo bez nich cała pętla weryfikacji z każdego
kolejnego zadania jest fikcją: jawny `schemes:` (bez niego `xcodebuild -scheme`
nie ma czego uruchomić, a autogenerowany schemat aplikacji nie musi zawierać
akcji testowej), jawne `TEST_HOST` i `BUNDLE_LOADER` (`@testable import`
aplikacji bez hosta się nie linkuje) oraz `DEVELOPMENT_TEAM` w pliku, nie w UI
Xcode — bo `xcodegen generate` odtwarza projekt przy każdym zadaniu i wybór
zespołu klikniętego w Xcode przepada.

Podmień `TWOJ_TEAM_ID` na swój identyfikator zespołu. Znajdziesz go w Xcode →
Settings → Accounts → zaznacz zespół → Team ID, albo tak:

```bash
plutil -p ~/Library/Preferences/com.apple.dt.Xcode.plist \
  | grep -A 6 IDEProvisioningTeams | grep -i teamID
```

```yaml
name: CustomWhisperMobile
options:
  bundleIdPrefix: com.customwhisper.mobile
  deploymentTarget:
    iOS: "17.0"
  xcodeVersion: "16.0"
  createIntermediateGroups: true

settings:
  base:
    DEVELOPMENT_TEAM: TWOJ_TEAM_ID
    CODE_SIGN_STYLE: Automatic

packages:
  FluidAudio:
    url: https://github.com/FluidInference/FluidAudio.git
    exactVersion: "0.7.9"

targets:
  CustomWhisperMobile:
    type: application
    platform: iOS
    sources:
      - path: CustomWhisperMobile
        excludes:
          - Info.plist
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.customwhisper.mobile.CustomWhisperMobile
        PRODUCT_NAME: CustomWhisperMobile
        MARKETING_VERSION: "0.1.0"
        CURRENT_PROJECT_VERSION: "1"
        SWIFT_VERSION: "5.9"
        IPHONEOS_DEPLOYMENT_TARGET: "17.0"
        GENERATE_INFOPLIST_FILE: false
        INFOPLIST_FILE: CustomWhisperMobile/Info.plist
        TARGETED_DEVICE_FAMILY: "1"
    dependencies:
      - package: FluidAudio
        product: FluidAudio

  CustomWhisperMobileTests:
    type: bundle.unit-test
    platform: iOS
    sources:
      - path: CustomWhisperMobileTests
    dependencies:
      - target: CustomWhisperMobile
    settings:
      base:
        SWIFT_VERSION: "5.9"
        IPHONEOS_DEPLOYMENT_TARGET: "17.0"
        GENERATE_INFOPLIST_FILE: true
        PRODUCT_BUNDLE_IDENTIFIER: com.customwhisper.mobile.CustomWhisperMobileTests
        TEST_HOST: "$(BUILT_PRODUCTS_DIR)/CustomWhisperMobile.app/CustomWhisperMobile"
        BUNDLE_LOADER: "$(TEST_HOST)"

schemes:
  CustomWhisperMobile:
    build:
      targets:
        CustomWhisperMobile: all
        CustomWhisperMobileTests: [test]
    run:
      config: Debug
    test:
      config: Debug
      targets:
        - CustomWhisperMobileTests
```

- [ ] **Step 2: Napisz `Info.plist`**

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>pl</string>
    <key>CFBundleExecutable</key>
    <string>$(EXECUTABLE_NAME)</string>
    <key>CFBundleIdentifier</key>
    <string>$(PRODUCT_BUNDLE_IDENTIFIER)</string>
    <key>CFBundleName</key>
    <string>$(PRODUCT_NAME)</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$(MARKETING_VERSION)</string>
    <key>CFBundleVersion</key>
    <string>$(CURRENT_PROJECT_VERSION)</string>
    <key>NSMicrophoneUsageDescription</key>
    <string>Mikrofon jest potrzebny do dyktowania. Nagranie nigdy nie opuszcza telefonu.</string>
    <key>UILaunchScreen</key>
    <dict/>
    <key>UISupportedInterfaceOrientations</key>
    <array>
        <string>UIInterfaceOrientationPortrait</string>
    </array>
</dict>
</plist>
```

- [ ] **Step 3: Napisz failujący test**

`CustomWhisperMobileTests/DictationStateTests.swift`:

```swift
import Testing
@testable import CustomWhisperMobile

@Suite("DictationState")
struct DictationStateTests {

    @Test("tylko recording jest stanem nagrywania")
    func recordingFlag() {
        #expect(DictationState.recording.isRecording)
        #expect(!DictationState.idle.isRecording)
        #expect(!DictationState.finalizing.isRecording)
    }

    @Test("modelUnavailable rozróżnia pobieranie od wczytywania")
    func modelUnavailableDistinguishes() {
        let download = DictationState.modelUnavailable(needsDownload: true)
        let load = DictationState.modelUnavailable(needsDownload: false)
        #expect(download != load)
        #expect(download.statusText == "Pobierz model")
        #expect(load.statusText == "Wczytaj model")
    }

    @Test("statusText opisuje pozostałe stany po polsku")
    func statusTexts() {
        #expect(DictationState.idle.statusText == "Gotowy")
        #expect(DictationState.recording.statusText == "Nagrywam…")
        #expect(DictationState.finalizing.statusText == "Kończę…")
        #expect(DictationState.preparingModel(0.5).statusText == "Przygotowuję model… 50%")
        #expect(DictationState.error("padło").statusText == "Błąd: padło")
    }
}
```

- [ ] **Step 4: Wygeneruj projekt i potwierdź, że test failuje**

```bash
cd /Users/mateusz/Desktop/Projects/playground/customWhisperMobile
xcodegen generate
xcodebuild -list -project CustomWhisperMobile.xcodeproj
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```

Oczekiwane: `xcodebuild -list` wypisuje schemat `CustomWhisperMobile` (jeśli
nie — `schemes:` w `project.yml` jest źle wcięte i żadna późniejsza weryfikacja
nie znaczy nic), a `test` kończy się błędem kompilacji
`cannot find 'DictationState' in scope`.

- [ ] **Step 5: Zaimplementuj `DictationState`**

`CustomWhisperMobile/Core/DictationState.swift`:

```swift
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
```

- [ ] **Step 6: Dodaj minimalny `App.swift`, żeby target się linkował**

```swift
import SwiftUI

@main
struct CustomWhisperMobileApp: App {
    var body: some Scene {
        WindowGroup {
            Text(DictationState.idle.statusText)
        }
    }
}
```

- [ ] **Step 7: Uruchom testy — mają przejść**

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 \
  | grep -E "Test run with|TEST SUCCEEDED|TEST FAILED|error:"
```

Oczekiwane: `TEST SUCCEEDED` **oraz** linia `Test run with 3 tests passed`.
Samo `TEST SUCCEEDED` bez linii `Test run with …` znaczy, że schemat nie odpalił
bundla testowego — wróć do `project.yml`, zanim ruszysz dalej. Ten sam warunek
obowiązuje przy każdym późniejszym uruchomieniu testów w tym planie.

- [ ] **Step 8: Commit**

```bash
printf '.DS_Store\n.build/\nDerivedData/\n*.xcodeproj\nxcuserdata/\nspike/\n' > .gitignore
git add -A
git commit -m "feat: szkielet projektu XcodeGen i enum stanu dyktowania"
```

---

### Task 3: Kontrakty współpracowników i atrapy

**Files:**
- Create: `CustomWhisperMobile/Core/TranscriptUpdate.swift`
- Create: `CustomWhisperMobile/Core/Contracts.swift`
- Create: `CustomWhisperMobileTests/Fakes.swift`

**Interfaces:**
- Consumes: nic
- Produces: `TranscriptUpdate(text: String, isConfirmed: Bool)`; protokoły `AudioTapping`, `Transcribing`, `ClipboardWriting`, `DraftStoring`, `RecordStoring`, `BackgroundActivityGranting`; atrapy `FakeTap`, `FakeTranscriber`, `FakeClipboard`, `FakeDraftStore`, `FakeRecordStore`, `FakeBackgroundActivity` oraz `CallLog` (klasa rejestrująca kolejność wywołań przez `append(_:)` i wystawiająca `entries: [String]`).

- [ ] **Step 1: Zdefiniuj własny typ update'u**

`CustomWhisperMobile/Core/TranscriptUpdate.swift`:

```swift
import Foundation

/// Nasz własny typ, celowo NIE `StreamingTranscriptionUpdate` z FluidAudio.
/// Dzięki temu testy koordynatora nie zależą od biblioteki, a podmiana silnika
/// na WhisperKit nie rusza ani koordynatora, ani jego testów.
struct TranscriptUpdate: Equatable, Sendable {
    let text: String
    let isConfirmed: Bool
}
```

- [ ] **Step 2: Zdefiniuj protokoły**

`CustomWhisperMobile/Core/Contracts.swift`:

```swift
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
```

- [ ] **Step 3: Napisz atrapy**

`CustomWhisperMobileTests/Fakes.swift`:

```swift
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
```

- [ ] **Step 4: Potwierdź, że projekt się kompiluje**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED` (nadal 3 testy — atrapy jeszcze nikt nie używa, ale muszą się kompilować).

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "feat: protokoly wspolpracownikow i atrapy testowe"
```

---

### Task 4: DraftStore — szkic odzyskiwania

**Files:**
- Create: `CustomWhisperMobile/Services/DraftStore.swift`
- Test: `CustomWhisperMobileTests/DraftStoreTests.swift`

**Interfaces:**
- Consumes: `DraftStoring` z zadania 3
- Produces: `final class DraftStore: DraftStoring` z `init(defaults: UserDefaults = .standard)`

- [ ] **Step 1: Napisz failujące testy**

`CustomWhisperMobileTests/DraftStoreTests.swift`:

```swift
import Foundation
import Testing
@testable import CustomWhisperMobile

@Suite("DraftStore")
struct DraftStoreTests {

    /// Każdy test dostaje własną izolowaną instancję UserDefaults.
    private func makeStore() -> (DraftStore, UserDefaults) {
        let suite = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (DraftStore(defaults: defaults), defaults)
    }

    @Test("świeży magazyn nie ma szkicu")
    func emptyByDefault() {
        let (store, _) = makeStore()
        #expect(store.load() == nil)
    }

    @Test("zapisany szkic da się odczytać")
    func saveThenLoad() {
        let (store, _) = makeStore()
        store.save("dzień dobry")
        #expect(store.load() == "dzień dobry")
    }

    @Test("kolejny zapis nadpisuje poprzedni")
    func saveOverwrites() {
        let (store, _) = makeStore()
        store.save("pierwszy")
        store.save("drugi")
        #expect(store.load() == "drugi")
    }

    @Test("clear usuwa szkic")
    func clearRemoves() {
        let (store, _) = makeStore()
        store.save("do wyrzucenia")
        store.clear()
        #expect(store.load() == nil)
    }

    @Test("pusty tekst nie tworzy szkicu")
    func emptyTextIsNotADraft() {
        let (store, _) = makeStore()
        store.save("")
        #expect(store.load() == nil)
    }

    @Test("szkic przeżywa nową instancję na tych samych defaults")
    func survivesNewInstance() {
        let (store, defaults) = makeStore()
        store.save("przetrwaj")
        let reborn = DraftStore(defaults: defaults)
        #expect(reborn.load() == "przetrwaj")
    }
}
```

- [ ] **Step 2: Uruchom i potwierdź fail**

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```

Oczekiwane: `cannot find 'DraftStore' in scope`.

- [ ] **Step 3: Zaimplementuj**

`CustomWhisperMobile/Services/DraftStore.swift`:

```swift
import Foundation

/// Trzyma tekst niedokończonego dyktowania, żeby ubicie apki w połowie
/// sześciominutowego nagrania nie kosztowało całej treści.
final class DraftStore: DraftStoring {

    private static let key = "pendingDictationDraft"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func save(_ text: String) {
        guard !text.isEmpty else { return }
        defaults.set(text, forKey: Self.key)
    }

    func load() -> String? {
        guard let text = defaults.string(forKey: Self.key), !text.isEmpty else {
            return nil
        }
        return text
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}
```

- [ ] **Step 4: Uruchom testy — mają przejść**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 9 testów.

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "feat: magazyn szkicu niedokonczonego dyktowania"
```

---

### Task 5: DictationCoordinator — start i szczęśliwa ścieżka stopu

**Files:**
- Create: `CustomWhisperMobile/Core/DictationCoordinator.swift`
- Test: `CustomWhisperMobileTests/DictationCoordinatorTests.swift`

**Interfaces:**
- Consumes: `DictationState`, `TranscriptUpdate`, wszystkie protokoły z zadania 3
- Produces: `@Observable @MainActor final class DictationCoordinator` z `init(tap:transcriber:clipboard:drafts:records:background:now:)` (`now: @escaping () -> Date = Date.init`), właściwościami `state`, `confirmedText`, `volatileText`, `level`, `displayText` oraz metodami `markModelReady()`, `markPreparing(progress:)`, `markModelUnavailable(needsDownload:)`, `start() async`, `stop() async`

- [ ] **Step 1: Napisz failujące testy**

`CustomWhisperMobileTests/DictationCoordinatorTests.swift`:

```swift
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
```

- [ ] **Step 2: Uruchom i potwierdź fail**

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```

Oczekiwane: `cannot find 'DictationCoordinator' in scope`.

- [ ] **Step 3: Zaimplementuj koordynator**

`CustomWhisperMobile/Core/DictationCoordinator.swift`:

```swift
import AVFoundation
import Foundation
import Observation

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

    func stop() async {
        guard state == .recording else { return }
        state = .finalizing

        // Finalizacja musi przeżyć swipe out — bez zasobu tła iOS zawiesza
        // proces w środku `finish()`.
        background.begin("finalizacja dyktowania")

        tap.stop()
        // Tap nie zeruje poziomu przy zatrzymaniu — wskaźnik zostałby zawieszony
        // na ostatniej wartości.
        level = 0
        audioContinuation?.finish()
        audioContinuation = nil
        updatePump?.cancel()
        updatePump = nil

        // Migawka, PÓKI jesteśmy na pierwszym planie: dostęp do schowka z tła
        // nie jest gwarantowany, a po swipe oucie użytkownik już celuje we
        // Wklej. Pełny wynik nadpisze ją za chwilę.
        let snapshot = displayText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !snapshot.isEmpty {
            clipboard.write(snapshot)
            drafts.save(snapshot)
        }

        let duration = startedAt.map { now().timeIntervalSince($0) } ?? 0
        startedAt = nil

        let text: String
        do {
            text = try await transcriber.finish()
        } catch {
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
        clipboard.write(trimmed)
        records.save(text: trimmed, audioDuration: duration)
        drafts.clear()

        confirmedText = trimmed
        volatileText = ""
        background.end()
        state = .idle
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
```


- [ ] **Step 4: Uruchom testy — mają przejść**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 19 testów.

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "feat: koordynator dyktowania ze sciezka start-stop"
```

---

### Task 6: DictationCoordinator — mapowanie update'ów i szkic

**Files:**
- Modify: `CustomWhisperMobileTests/DictationCoordinatorTests.swift` (dopisz nowy suite na końcu pliku)

**Interfaces:**
- Consumes: `DictationCoordinator` z zadania 5
- Produces: nic nowego — to zadanie weryfikuje zachowanie już zaimplementowane w `apply(_:)`

- [ ] **Step 1: Dopisz suite testowy**

Dopisz na końcu `CustomWhisperMobileTests/DictationCoordinatorTests.swift`:

```swift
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
```

- [ ] **Step 2: Uruchom testy**

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 27 testów. Jeśli któryś failuje, popraw `apply(_:)` albo `start()` w `DictationCoordinator.swift` — testy opisują zamierzone zachowanie.

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "test: mapowanie strumienia transkrypcji i zrzut szkicu"
```

---

### Task 7: DictationCoordinator — przypadki brzegowe

**Files:**
- Modify: `CustomWhisperMobile/Core/DictationCoordinator.swift` (dodaj `toggle()` i `handleMemoryPressure()`)
- Modify: `CustomWhisperMobileTests/DictationCoordinatorTests.swift` (dopisz suite na końcu)

**Interfaces:**
- Consumes: `DictationCoordinator` z zadania 5
- Produces: `func toggle() async` (start gdy `.idle`, stop gdy `.recording`, nic w pozostałych stanach); `func handleMemoryPressure() async` (gdy `.recording`: finalizuje **i** kończy w `.modelUnavailable(needsDownload: false)`, żeby model dał się wyładować; gdy `.idle`: od razu `.modelUnavailable(needsDownload: false)`)

**Uwaga o kolejności przy presji pamięci:** finalizacja uruchamia inferencję,
czyli w chwili ostrzeżenia o pamięci **zwiększa** jej zużycie. Dlatego ratunek
tekstu (migawka do schowka i szkicu) siedzi w `stop()` **przed** `finish()` —
zadanie 5 już to zapewnia i te testy tego pilnują.

- [ ] **Step 1: Napisz failujące testy**

Dopisz na końcu `CustomWhisperMobileTests/DictationCoordinatorTests.swift`:

```swift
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
```

- [ ] **Step 2: Uruchom i potwierdź fail**

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```

Oczekiwane: `value of type 'DictationCoordinator' has no member 'toggle'`.

- [ ] **Step 3: Dodaj brakujące metody**

W `CustomWhisperMobile/Core/DictationCoordinator.swift`, w sekcji `// MARK: - Cykl dyktowania`, po `stop()`:

```swift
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
```

- [ ] **Step 4: Uruchom testy — mają przejść**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 38 testów.

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "feat: toggle, presja pamieci i przypadki brzegowe koordynatora"
```

---

## Faza 2 — adaptery

### Task 8: TranscriptionRecord i RecordStore

**Files:**
- Create: `CustomWhisperMobile/Models/TranscriptionRecord.swift`
- Create: `CustomWhisperMobile/Services/RecordStore.swift`
- Test: `CustomWhisperMobileTests/TranscriptionRecordTests.swift`

**Interfaces:**
- Consumes: `RecordStoring` z zadania 3
- Produces: `@Model final class TranscriptionRecord` z polami `id`, `text`, `date`, `audioDuration`, `modelVersion` i właściwościami `formattedDate`, `formattedDuration`, `textPreview`; `final class RecordStore: RecordStoring` z `init(context: ModelContext)`

- [ ] **Step 1: Napisz failujące testy**

`CustomWhisperMobileTests/TranscriptionRecordTests.swift`:

```swift
import Foundation
import Testing
@testable import CustomWhisperMobile

@Suite("TranscriptionRecord")
struct TranscriptionRecordTests {

    @Test("krótkie nagranie formatowane w sekundach")
    func shortDuration() {
        let record = TranscriptionRecord(text: "x", audioDuration: 42)
        #expect(record.formattedDuration == "42 s")
    }

    @Test("długie nagranie formatowane w minutach i sekundach")
    func longDuration() {
        let record = TranscriptionRecord(text: "x", audioDuration: 185)
        #expect(record.formattedDuration == "3 min 5 s")
    }

    @Test("równe minuty bez reszty sekund")
    func exactMinutes() {
        let record = TranscriptionRecord(text: "x", audioDuration: 120)
        #expect(record.formattedDuration == "2 min")
    }

    @Test("krótki tekst nie jest skracany")
    func shortPreview() {
        let record = TranscriptionRecord(text: "Krótkie zdanie.", audioDuration: 1)
        #expect(record.textPreview == "Krótkie zdanie.")
    }

    @Test("długi tekst skracany z wielokropkiem")
    func longPreview() {
        let long = String(repeating: "a", count: 200)
        let record = TranscriptionRecord(text: long, audioDuration: 1)
        #expect(record.textPreview.count == 123)
        #expect(record.textPreview.hasSuffix("…"))
    }

    @Test("domyślna wersja modelu to v3")
    func defaultModelVersion() {
        let record = TranscriptionRecord(text: "x", audioDuration: 1)
        #expect(record.modelVersion == "v3")
    }
}
```

- [ ] **Step 2: Uruchom i potwierdź fail**

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```

Oczekiwane: `cannot find 'TranscriptionRecord' in scope`.

- [ ] **Step 3: Zaimplementuj model**

`CustomWhisperMobile/Models/TranscriptionRecord.swift`:

```swift
import Foundation
import SwiftData

@Model
final class TranscriptionRecord {
    var id: UUID
    var text: String
    var date: Date
    var audioDuration: TimeInterval
    var modelVersion: String

    init(
        text: String,
        audioDuration: TimeInterval,
        modelVersion: String = "v3",
        date: Date = Date()
    ) {
        self.id = UUID()
        self.text = text
        self.date = date
        self.audioDuration = audioDuration
        self.modelVersion = modelVersion
    }

    var formattedDate: String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    var formattedDuration: String {
        let total = Int(audioDuration)
        guard total >= 60 else { return "\(total) s" }
        let minutes = total / 60
        let seconds = total % 60
        return seconds == 0 ? "\(minutes) min" : "\(minutes) min \(seconds) s"
    }

    var textPreview: String {
        let limit = 122
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "…"
    }
}
```

- [ ] **Step 4: Zaimplementuj magazyn**

`CustomWhisperMobile/Services/RecordStore.swift`:

```swift
import Foundation
import SwiftData

/// Cienki adapter SwiftData. Istnieje po to, żeby koordynator nie musiał znać
/// `ModelContext` i dał się testować bez kontenera.
///
/// Zapis jest **synchroniczny**, nie odroczony do osobnego `Task`. Koordynator
/// woła go już z głównego aktora, a odroczenie kończyłoby się tym, że po swipe
/// oucie iOS zawiesza proces przed wykonaniem zadania i transkrypcja nie trafia
/// do historii — mimo że schowek już ją ma.
@MainActor
final class RecordStore: RecordStoring {

    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func save(text: String, audioDuration: TimeInterval) {
        context.insert(
            TranscriptionRecord(text: text, audioDuration: audioDuration)
        )
        try? context.save()
    }
}
```

- [ ] **Step 5: Uruchom testy — mają przejść**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 44 testów.

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "feat: model SwiftData historii transkrypcji i jego magazyn"
```

---

### Task 9: Clipboard

**Files:**
- Create: `CustomWhisperMobile/Services/Clipboard.swift`

**Interfaces:**
- Consumes: `ClipboardWriting` z zadania 3
- Produces: `final class Clipboard: ClipboardWriting`

- [ ] **Step 1: Zaimplementuj**

`CustomWhisperMobile/Services/Clipboard.swift`:

```swift
import UIKit

/// Zapis do schowka systemowego. Bez testu jednostkowego — jedna linia
/// delegacji do UIKit; wartość testowa leży w `FakeClipboard` po stronie
/// koordynatora, gdzie sprawdzamy CO i W JAKIEJ KOLEJNOŚCI się zapisuje.
final class Clipboard: ClipboardWriting {
    func write(_ text: String) {
        UIPasteboard.general.string = text
    }
}
```

- [ ] **Step 2: Potwierdź kompilację**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 44 testów.

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "feat: zapis do schowka systemowego"
```

---

### Task 10: ModelStore — polityka pobierania, postęp i wczytanie modelu

**Files:**
- Create: `CustomWhisperMobile/Core/AppConstants.swift`
- Create: `CustomWhisperMobile/Core/DownloadPolicy.swift`
- Create: `CustomWhisperMobile/Services/ModelStore.swift`
- Test: `CustomWhisperMobileTests/DownloadPolicyTests.swift`

**Interfaces:**
- Consumes: FluidAudio `AsrModels`, `AsrModelVersion`; pomiar z zadania 1
- Produces: `enum AppConstants` ze stałymi `expectedModelBytes: Int64` i `streamingChunkSeconds: Double`; `enum DownloadDecision: Equatable` (`allowed`, `notEnoughSpace(needBytes:freeBytes:)`, `expensiveNetwork`, `offline`) oraz `enum DownloadPolicy` z `static func decide(freeBytes:requiredBytes:isReachable:isExpensive:userAllowsExpensive:) -> DownloadDecision`; `enum ModelStoreError: LocalizedError`; `@Observable @MainActor final class ModelStore` z `private(set) var models: AsrModels?`, `private(set) var progress: Double`, `private(set) var isPreparing: Bool`, `var allowsExpensiveNetwork: Bool`, `private(set) var needsExpensiveConsent: Bool`, `var onProgress: (@MainActor (Double) -> Void)?`, `var isReady: Bool`, `func modelsExistOnDisk() -> Bool`, `func prepare() async throws`, `func unload()`

Trzy rzeczy, których pierwotna wersja tego zadania nie robiła, a bez których
spec jest niespełniony albo apka szkodzi użytkownikowi:

1. **Bramka sieci.** FluidAudio pobiera przez `URLSessionConfiguration.default`
   (`ModelRegistry.swift:88–97`), w której dostęp przez komórkę i sieć
   „kosztowną" jest włączony. Obietnicy „domyślnie tylko Wi-Fi" nie da się
   spełnić w bibliotece — trzeba zapytać `NWPathMonitor` **przed** wywołaniem
   pobrania.
2. **Sprawdzenie miejsca na dysku.** Bez tego pobranie pada w połowie na pełnym
   telefonie, a użytkownik dostaje surowy błąd sieci.
3. **Blokada powtórnego wejścia.** `prepare()` bez niej odpala drugie pobranie
   600 MB przy drugim stuknięciu przycisku.

Do tego dwa drobiazgi z inwersji: katalog modelu leży w Application Support,
czyli **wchodzi do backupu iCloud** (600 MB na darmo) — wykluczamy go jawnie.
Oraz: `DownloadUtils.loadModels` po nieudanym pierwszym wczytaniu **kasuje
katalog modelu i pobiera go ponownie**, więc awaria wczytania może po cichu
kosztować drugie 600 MB — to trafia do komentarza, żeby nikt nie zdiagnozował
tego jako „apka pobiera model w pętli".

- [ ] **Step 1: Zapisz stałe z pomiaru fazy 0**

Odczytaj z `docs/superpowers/measurements/faza-0-spike.md` rozmiar modelu na
dysku oraz wybraną wartość `chunkSeconds` i wstaw poniżej.

`CustomWhisperMobile/Core/AppConstants.swift`:

```swift
import Foundation

enum AppConstants {
    /// Rozmiar Parakeet TDT v3 na dysku, zmierzony w fazie 0 na iPhonie 15.
    /// Używany do oszacowania postępu pobierania i do sprawdzenia miejsca —
    /// FluidAudio 0.7.9 nie wystawia postępu przez publiczne API `AsrModels`.
    /// PODMIEŃ na wartość z docs/superpowers/measurements/faza-0-spike.md.
    static let expectedModelBytes: Int64 = 600_000_000

    /// Okno streamingu. Decyzja projektowa: **najniższa wartość, która
    /// przechodzi bramki fazy 0** — pierwszy tekst po ~5 s mówienia (3 s okna
    /// + 2 s prawego kontekstu) zamiast ~13 s przy domyślnym `.streaming`.
    ///
    /// Cena jest w mocy obliczeniowej: każde okno przelicza 2 s lewego
    /// kontekstu + 3 s właściwe + 2 s prawego, czyli 7 s audio na każde 3 s
    /// postępu. Jeśli pomiar z fazy 0 pokazał, że A16 tego nie wyrabia
    /// (opóźnienie ≥ 5 s na 60 s audio) albo że jakość polskiego wyraźnie
    /// spada — PODMIEŃ na 5.0, a w ostateczności na 11.0, zgodnie z drabinką
    /// z docs/superpowers/measurements/faza-0-spike.md.
    static let streamingChunkSeconds: Double = 3.0
}
```

- [ ] **Step 2: Napisz failujące testy polityki pobierania**

`CustomWhisperMobileTests/DownloadPolicyTests.swift`:

```swift
import Foundation
import Testing
@testable import CustomWhisperMobile

@Suite("DownloadPolicy")
struct DownloadPolicyTests {

    private let modelBytes: Int64 = 600_000_000

    @Test("Wi-Fi, dużo miejsca → wolno pobierać")
    func happyPath() {
        let decision = DownloadPolicy.decide(
            freeBytes: 5_000_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: false, userAllowsExpensive: false
        )
        #expect(decision == .allowed)
    }

    @Test("brak sieci → offline")
    func noNetwork() {
        let decision = DownloadPolicy.decide(
            freeBytes: 5_000_000_000, requiredBytes: modelBytes,
            isReachable: false, isExpensive: false, userAllowsExpensive: false
        )
        #expect(decision == .offline)
    }

    @Test("komórka bez zgody → wstrzymaj")
    func cellularWithoutConsent() {
        let decision = DownloadPolicy.decide(
            freeBytes: 5_000_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: true, userAllowsExpensive: false
        )
        #expect(decision == .expensiveNetwork)
    }

    @Test("komórka ze zgodą → wolno pobierać")
    func cellularWithConsent() {
        let decision = DownloadPolicy.decide(
            freeBytes: 5_000_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: true, userAllowsExpensive: true
        )
        #expect(decision == .allowed)
    }

    @Test("za mało miejsca → policzony zapas na kompilację CoreML")
    func notEnoughSpace() {
        let decision = DownloadPolicy.decide(
            freeBytes: 700_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: false, userAllowsExpensive: false
        )
        #expect(decision == .notEnoughSpace(
            needBytes: 900_000_000, freeBytes: 700_000_000
        ))
    }

    @Test("brak miejsca ma pierwszeństwo nad pytaniem o komórkę")
    func spaceBeatsNetworkKind() {
        let decision = DownloadPolicy.decide(
            freeBytes: 100_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: true, userAllowsExpensive: true
        )
        #expect(decision == .notEnoughSpace(
            needBytes: 900_000_000, freeBytes: 100_000_000
        ))
    }
}
```

- [ ] **Step 3: Uruchom i potwierdź fail**

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```

Oczekiwane: `cannot find 'DownloadPolicy' in scope`.

- [ ] **Step 4: Zaimplementuj politykę**

`CustomWhisperMobile/Core/DownloadPolicy.swift`:

```swift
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
```

- [ ] **Step 5: Zaimplementuj magazyn modelu**

`CustomWhisperMobile/Services/ModelStore.swift`:

```swift
import Foundation
import Network
import Observation
import FluidAudio

enum ModelStoreError: LocalizedError {
    case notEnoughSpace(needBytes: Int64, freeBytes: Int64)
    case expensiveNetwork
    case offline

    var errorDescription: String? {
        switch self {
        case .notEnoughSpace(let need, let free):
            let needMB = need / 1_000_000
            let freeMB = free / 1_000_000
            return "Za mało miejsca: potrzeba około \(needMB) MB, wolne \(freeMB) MB."
        case .expensiveNetwork:
            return "Jesteś na transmisji komórkowej. Model waży około 600 MB."
        case .offline:
            return "Brak połączenia z siecią. Model trzeba pobrać raz."
        }
    }
}

/// Pobiera i wczytuje Parakeet TDT v3.
///
/// FluidAudio 0.7.9 nie wystawia postępu pobierania — `DownloadUtils.ProgressHandler`
/// istnieje, ale ścieżka pobierania używa prywatnego handlera, który tylko
/// loguje. Postęp szacujemy więc, odpytując rozmiar katalogu docelowego co 0,5 s
/// i dzieląc przez zmierzoną stałą.
///
/// Uwaga na `DownloadUtils.loadModels`: po nieudanym pierwszym wczytaniu kasuje
/// katalog modelu i pobiera go ponownie. Awaria wczytania (np. przy presji
/// pamięci) może więc kosztować drugie 600 MB — to nie pętla w naszym kodzie.
@Observable
@MainActor
final class ModelStore {

    private(set) var models: AsrModels?
    private(set) var progress: Double = 0
    private(set) var isPreparing = false

    /// Jawna zgoda użytkownika na pobranie przez transmisję komórkową.
    /// Domyślnie wyłączona — spec obiecuje „domyślnie tylko Wi-Fi".
    var allowsExpensiveNetwork = false

    /// Ustawiane, gdy pobranie wstrzymała komórka. Bramka pokazuje wtedy
    /// przycisk „Pobierz mimo to", zamiast zostawiać użytkownika z komunikatem
    /// bez wyjścia.
    private(set) var needsExpensiveConsent = false

    /// Podłączany przez `App` do `DictationCoordinator.markPreparing(progress:)`.
    /// Bez tego mostka stan `.preparingModel` nigdy nie występuje i 600 MB leci
    /// bez paska postępu.
    var onProgress: (@MainActor (Double) -> Void)?

    var isReady: Bool { models != nil }

    private var pollTask: Task<Void, Never>?
    private var inFlight: Task<Void, Error>?
    private let monitor = NWPathMonitor()
    private var latestPath: NWPath?

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.latestPath = path }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
    }

    deinit {
        monitor.cancel()
    }

    private var cacheDirectory: URL {
        AsrModels.defaultCacheDirectory(for: .v3)
    }

    func modelsExistOnDisk() -> Bool {
        AsrModels.modelsExist(at: cacheDirectory, version: .v3)
    }

    /// Powtórne wywołanie w trakcie pobierania **dołącza się** do trwającego
    /// zadania, nie startuje drugiego pobrania 600 MB.
    func prepare() async throws {
        guard models == nil else { return }

        if let inFlight {
            try await inFlight.value
            return
        }

        let task = Task { try await self.run() }
        inFlight = task
        defer { inFlight = nil }
        try await task.value
    }

    func unload() {
        models = nil
        setProgress(0)
    }

    // MARK: - Prywatne

    private func run() async throws {
        let alreadyDownloaded = modelsExistOnDisk()
        needsExpensiveConsent = false

        if !alreadyDownloaded {
            let path = await waitForPath()
            let decision = DownloadPolicy.decide(
                freeBytes: Self.freeBytes(),
                requiredBytes: AppConstants.expectedModelBytes,
                // Gdy monitor nic nie powiedział, nie blokujemy użytkownika
                // własną niewiedzą — próbujemy pobrać.
                isReachable: path.map { $0.status == .satisfied } ?? true,
                isExpensive: path.map { $0.isExpensive || $0.isConstrained } ?? false,
                userAllowsExpensive: allowsExpensiveNetwork
            )

            switch decision {
            case .allowed:
                break
            case .offline:
                throw ModelStoreError.offline
            case .expensiveNetwork:
                needsExpensiveConsent = true
                throw ModelStoreError.expensiveNetwork
            case .notEnoughSpace(let need, let free):
                throw ModelStoreError.notEnoughSpace(needBytes: need, freeBytes: free)
            }
        }

        isPreparing = true
        setProgress(alreadyDownloaded ? 0 : 0.01)

        defer {
            isPreparing = false
            pollTask?.cancel()
            pollTask = nil
        }

        if !alreadyDownloaded { startPollingProgress() }

        models = try await AsrModels.downloadAndLoad(version: .v3)
        Self.excludeFromBackup(cacheDirectory)
        setProgress(1)
    }

    private func setProgress(_ value: Double) {
        progress = value
        onProgress?(value)
    }

    /// Poczekaj chwilę na pierwszą odpowiedź monitora sieci — `currentPath`
    /// zaraz po starcie potrafi zwracać `.requiresConnection`, co wyglądałoby
    /// jak brak internetu.
    private func waitForPath() async -> NWPath? {
        for _ in 0..<10 {
            if let latestPath { return latestPath }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return latestPath
    }

    private func startPollingProgress() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                let bytes = Self.directorySize(self.cacheDirectory)
                let fraction = Double(bytes) / Double(AppConstants.expectedModelBytes)
                // Zatrzymaj się na 0,99 — jedynkę stawia dopiero udane wczytanie.
                self.setProgress(min(max(fraction, 0.01), 0.99))
            }
        }
    }

    private static func freeBytes() -> Int64 {
        let url = URL.applicationSupportDirectory
        let values = try? url.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        )
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// 600 MB odtwarzalnego modelu nie ma czego szukać w backupie iCloud.
    private static func excludeFromBackup(_ url: URL) {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    private static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            total += Int64(size ?? 0)
        }
        return total
    }
}
```

- [ ] **Step 6: Uruchom testy — mają przejść**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 50 testów.

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "feat: polityka pobierania modelu, postep i wykluczenie z backupu"
```

---

### Task 11: MicrophoneTap

**Files:**
- Create: `CustomWhisperMobile/Services/MicrophoneTap.swift`

**Interfaces:**
- Consumes: `AudioTapping` z zadania 3
- Produces: `final class MicrophoneTap: AudioTapping, @unchecked Sendable` z `start(onBuffer:onLevel:)`, `stop()`, `static func permissionStatus() -> AVAudioApplication.recordPermission`, `static func requestPermission() async -> Bool`; `enum MicrophoneError: LocalizedError` z przypadkami `permissionDenied`, `noInput`

- [ ] **Step 1: Zaimplementuj**

`CustomWhisperMobile/Services/MicrophoneTap.swift`:

```swift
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
```

- [ ] **Step 2: Potwierdź kompilację**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 50 testów.

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "feat: tap mikrofonu z kopiowaniem buforow i sesja audio iOS"
```

---

### Task 12: StreamingTranscriber

**Files:**
- Create: `CustomWhisperMobile/Services/StreamingTranscriber.swift`

**Interfaces:**
- Consumes: `Transcribing` z zadania 3, `AppConstants` z zadania 10, FluidAudio `StreamingAsrManager`
- Produces: `final class StreamingTranscriber: Transcribing, @unchecked Sendable` z `init(modelProvider: @escaping @Sendable () async -> AsrModels?)`; `enum TranscriberError: LocalizedError` z przypadkiem `modelNotLoaded`

Dwie pułapki w API FluidAudio 0.7.9, które ten adapter musi zasłonić:

- `transcriptionUpdates` **nie jest strumieniem rozgłoszeniowym**. Każdy dostęp
  tworzy nowy `AsyncStream` i **nadpisuje** `updateContinuation` w aktorze
  (`StreamingAsrManager.swift:135–145`), a update wysłany, gdy kontynuacji nie
  ma, przepada. Dlatego strumień pobieramy raz, **przed** `start()`, i oddajemy
  zawsze ten sam.
- `finish()` nie domyka strumienia update'ów — robi to dopiero `cancel()`
  (`StreamingAsrManager.swift:208–214`). Bez tego pętla mostkująca wisi po
  zakończeniu dyktowania.

- [ ] **Step 1: Zaimplementuj**

`CustomWhisperMobile/Services/StreamingTranscriber.swift`:

```swift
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
```

- [ ] **Step 2: Potwierdź kompilację**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 50 testów.

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "feat: adapter StreamingAsrManager za protokolem Transcribing"
```

---

## Faza 3 — interfejs

### Task 13: Ekran dyktowania i bramka modelu

**Files:**
- Create: `CustomWhisperMobile/Views/ModelGateView.swift`
- Create: `CustomWhisperMobile/Views/DictationView.swift`
- Create: `CustomWhisperMobile/Views/HistoryView.swift` (zaślepka, pełna wersja w zadaniu 14)
- Create: `CustomWhisperMobile/Services/BackgroundActivity.swift`
- Modify: `CustomWhisperMobile/App.swift` (pełne złożenie zależności)

**Interfaces:**
- Consumes: `DictationCoordinator`, `ModelStore`, wszystkie adaptery z fazy 2
- Produces: `struct DictationView: View` z parametrami `coordinator`, `modelStore`, `onPrepareModel`; `struct ModelGateView: View`; `struct LevelMeter: View`; `@MainActor final class BackgroundActivity: BackgroundActivityGranting`; `DictationCoordinator.markError(_:)`; `App.swift` buduje graf zależności i wystawia `coordinator` oraz `modelStore` przez `@State`

- [ ] **Step 1: Napisz zasób tła**

`CustomWhisperMobile/Services/BackgroundActivity.swift`:

```swift
import UIKit

/// Prosi iOS o kilkanaście sekund na dokończenie transkrypcji po zejściu apki
/// z pierwszego planu. Bez tego proces bywa zawieszany w środku `finish()`.
///
/// `beginBackgroundTask` może zwrócić `.invalid` — wtedy po prostu nie mamy
/// dodatkowego czasu i finalizacja jest wyścigiem z zawieszeniem. Nie jest to
/// powód, żeby przerywać: migawka do schowka zdążyła się już zapisać.
@MainActor
final class BackgroundActivity: BackgroundActivityGranting {

    private var identifier: UIBackgroundTaskIdentifier = .invalid

    func begin(_ name: String) {
        guard identifier == .invalid else { return }
        identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            // Wygaśnięcie: zasób trzeba zwrócić, inaczej watchdog ubija apkę.
            Task { @MainActor [weak self] in self?.end() }
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
```

- [ ] **Step 2: Napisz bramkę modelu**

`CustomWhisperMobile/Views/ModelGateView.swift`:

```swift
import SwiftUI

/// Ekran zastępczy na czas pobierania lub wczytywania modelu.
struct ModelGateView: View {
    let needsDownload: Bool
    let progress: Double
    let isPreparing: Bool
    let errorMessage: String?
    let showExpensiveOverride: Bool
    let onPrepare: () -> Void
    let onPrepareOverCellular: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: needsDownload ? "arrow.down.circle" : "cpu")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)

            Text(needsDownload ? "Model do pobrania" : "Model do wczytania")
                .font(.title2.weight(.semibold))

            Text(needsDownload
                 ? "Parakeet v3 zajmuje około 600 MB. Pobierz go raz przez Wi-Fi — potem wszystko dzieje się offline."
                 : "Pliki są już na telefonie. Wczytanie zajmie kilka sekund.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            if isPreparing {
                if needsDownload {
                    ProgressView(value: progress)
                        .padding(.horizontal, 48)
                    Text("\(Int(progress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
            } else {
                Button(needsDownload ? "Pobierz model" : "Wczytaj model", action: onPrepare)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            // Domyślnie pobieramy tylko po Wi-Fi. Zgoda na komórkę jest jawna,
            // bo to 600 MB z pakietu danych.
            if showExpensiveOverride {
                Button("Pobierz mimo to przez komórkę", action: onPrepareOverCellular)
                    .font(.footnote)
            }
        }
    }
}
```

- [ ] **Step 3: Napisz ekran dyktowania**

`CustomWhisperMobile/Views/DictationView.swift`:

```swift
import SwiftUI

struct DictationView: View {
    let coordinator: DictationCoordinator
    let modelStore: ModelStore
    let onPrepareModel: () -> Void

    @State private var showHistory = false
    @State private var showCopied = false

    var body: some View {
        NavigationStack {
            Group {
                switch coordinator.state {
                case .modelUnavailable(let needsDownload):
                    gate(needsDownload: needsDownload, progress: 0,
                         isPreparing: false, errorMessage: nil)
                case .preparingModel(let progress):
                    gate(needsDownload: !modelStore.modelsExistOnDisk(),
                         progress: progress, isPreparing: true, errorMessage: nil)
                case .error(let message):
                    gate(needsDownload: !modelStore.modelsExistOnDisk(),
                         progress: 0, isPreparing: false, errorMessage: message)
                default:
                    dictationBody
                }
            }
            .navigationTitle("Dyktowanie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showHistory = true } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                }
            }
            .sheet(isPresented: $showHistory) { HistoryView() }
        }
    }

    private func gate(
        needsDownload: Bool, progress: Double,
        isPreparing: Bool, errorMessage: String?
    ) -> some View {
        ModelGateView(
            needsDownload: needsDownload,
            progress: progress,
            isPreparing: isPreparing,
            errorMessage: errorMessage,
            showExpensiveOverride: modelStore.needsExpensiveConsent,
            onPrepare: onPrepareModel,
            onPrepareOverCellular: {
                modelStore.allowsExpensiveNetwork = true
                onPrepareModel()
            }
        )
    }

    private var dictationBody: some View {
        VStack(spacing: 0) {
            transcriptArea
            Divider()
            controls
        }
        .overlay(alignment: .top) {
            if showCopied {
                Text("Skopiowano do schowka")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: coordinator.state) { previous, current in
            guard previous == .finalizing, current == .idle,
                  !coordinator.displayText.isEmpty else { return }
            withAnimation { showCopied = true }
            Task {
                try? await Task.sleep(for: .seconds(2))
                withAnimation { showCopied = false }
            }
        }
    }

    private var transcriptArea: some View {
        ScrollView {
            if coordinator.displayText.isEmpty {
                // FluidAudio oddaje tekst całymi oknami, więc pusty ekran na
                // starcie nagrywania jest normalny — przy oknie 3 s to ~5 s.
                // Musi wyglądać na czekanie, nie na zawieszenie, stąd jawna
                // zapowiedź zamiast samego migającego kursora.
                Text(coordinator.state.isRecording
                     ? "Słucham… pierwszy fragment tekstu pojawi się po kilku sekundach mówienia."
                     : "Stuknij mikrofon albo dwa razy w plecki telefonu.")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else {
                // Potwierdzony tekst pełną mocą, tymczasowy przygaszony —
                // widać, który fragment może się jeszcze zmienić.
                (Text(coordinator.confirmedText).foregroundStyle(.primary)
                 + Text(coordinator.volatileText.isEmpty
                        ? "" : " " + coordinator.volatileText)
                     .foregroundStyle(.secondary))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 16) {
            // Wskaźnik poziomu jest jedyną oznaką życia przez pierwsze
            // kilkanaście sekund — dlatego widoczny od pierwszej chwili.
            if coordinator.state.isRecording {
                LevelMeter(level: coordinator.level)
                    .frame(height: 6)
                    .padding(.horizontal, 40)
            }

            Text(coordinator.state.statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                Task { await coordinator.toggle() }
            } label: {
                Image(systemName: coordinator.state.isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 30))
                    .frame(width: 78, height: 78)
                    .background(coordinator.state.isRecording ? Color.red : Color.accentColor,
                                in: Circle())
                    .foregroundStyle(.white)
            }
            .disabled(coordinator.state == .finalizing)
        }
        .padding(.vertical, 24)
    }
}

/// Prosty wskaźnik poziomu wejścia.
struct LevelMeter: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Color.accentColor)
                    // RMS mowy rzadko przekracza 0,3 — skalujemy, żeby pasek żył.
                    .frame(width: geo.size.width * CGFloat(min(level * 3, 1)))
                    .animation(.linear(duration: 0.1), value: level)
            }
        }
    }
}
```

- [ ] **Step 4: Dodaj zaślepkę historii**

`DictationView` odwołuje się do `HistoryView`, która powstaje dopiero w zadaniu
14. Utwórz `CustomWhisperMobile/Views/HistoryView.swift`:

```swift
import SwiftUI

struct HistoryView: View {
    var body: some View { Text("Historia") }
}
```

- [ ] **Step 5: Złóż zależności w `App.swift`**

Zastąp całą zawartość `CustomWhisperMobile/App.swift`:

```swift
import SwiftUI
import SwiftData

@main
struct CustomWhisperMobileApp: App {

    private let container: ModelContainer
    private let drafts = DraftStore()

    @State private var modelStore: ModelStore
    @State private var coordinator: DictationCoordinator

    // @MainActor jest konieczne: ModelStore, DictationCoordinator i RecordStore
    // są izolowane do głównego aktora, a domyślny init struktury App nie jest.
    @MainActor
    init() {
        let container = try! ModelContainer(for: TranscriptionRecord.self)
        self.container = container

        // Jedna instancja, nie dwie — dlatego `modelStore` nie ma wartości
        // domyślnej przy deklaracji, tylko jest ustawiany tutaj.
        let store = ModelStore()
        _modelStore = State(initialValue: store)

        let transcriber = StreamingTranscriber(
            modelProvider: { @Sendable in await store.models }
        )
        _coordinator = State(initialValue: DictationCoordinator(
            tap: MicrophoneTap(),
            transcriber: transcriber,
            clipboard: Clipboard(),
            drafts: drafts,
            records: RecordStore(context: container.mainContext),
            background: BackgroundActivity()
        ))
    }

    var body: some Scene {
        WindowGroup {
            DictationView(
                coordinator: coordinator,
                modelStore: modelStore,
                onPrepareModel: { Task { await prepareModel() } }
            )
            .task { start() }
        }
        .modelContainer(container)
    }

    private func start() {
        // Mostek postępu: bez niego stan `.preparingModel` nigdy nie występuje,
        // a 600 MB leci bez paska.
        modelStore.onProgress = { progress in
            coordinator.markPreparing(progress: progress)
        }

        guard !modelStore.isReady else { return }

        // Model leżący na dysku wczytujemy sami — wczytanie trwa sekundy i nie
        // wymaga sieci, więc nie ma po co żądać stuknięcia.
        if modelStore.modelsExistOnDisk() {
            Task { await prepareModel() }
        } else {
            coordinator.markModelUnavailable(needsDownload: true)
        }
    }

    private func prepareModel() async {
        do {
            try await modelStore.prepare()
            coordinator.markModelReady()
        } catch {
            // `markModelUnavailable` nie pokazałoby powodu, a użytkownik musi
            // wiedzieć, czy to komórka, brak miejsca, czy brak sieci.
            coordinator.markError(error.localizedDescription)
        }
    }
}
```

`markError` to jedna brakująca metoda w koordynatorze. Dodaj ją w
`CustomWhisperMobile/Core/DictationCoordinator.swift`, w sekcji
`// MARK: - Gotowość modelu`:

```swift
    /// Błąd spoza cyklu dyktowania (np. pobieranie modelu). Nie przerywa
    /// trwającego nagrania.
    func markError(_ message: String) {
        switch state {
        case .recording, .finalizing: return
        default: state = .error(message)
        }
    }
```

- [ ] **Step 6: Zbuduj i uruchom na urządzeniu**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' build 2>&1 | tail -20
```

Oczekiwane: `BUILD SUCCEEDED`.

Następnie uruchom na fizycznym iPhonie 15 z Xcode (⌘R) i sprawdź ręcznie:
pobranie modelu pokazuje **rosnący** pasek postępu (jeśli pasek stoi w miejscu,
mostek `onProgress` jest niepodłączony), przycisk mikrofonu startuje nagrywanie,
wskaźnik poziomu reaguje na głos od pierwszej sekundy, tekst pojawia się po
kilku sekundach mówienia (tyle, ile wyszło z drabinki `chunkSeconds` w fazie 0),
a stop kopiuje i pokazuje pigułkę „Skopiowano".

- [ ] **Step 7: Commit**

```bash
git add -A
git commit -m "feat: ekran dyktowania, brama modelu i zasob tla na finalizacje"
```

---

### Task 14: Historia

**Files:**
- Modify: `CustomWhisperMobile/Views/HistoryView.swift` (zastąp zaślepkę z zadania 13)

**Interfaces:**
- Consumes: `TranscriptionRecord` z zadania 8
- Produces: `struct HistoryView: View`

- [ ] **Step 1: Zaimplementuj**

Zastąp całą zawartość `CustomWhisperMobile/Views/HistoryView.swift`:

```swift
import SwiftUI
import SwiftData

struct HistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \TranscriptionRecord.date, order: .reverse)
    private var records: [TranscriptionRecord]

    @State private var search = ""

    private var filtered: [TranscriptionRecord] {
        guard !search.isEmpty else { return records }
        return records.filter {
            $0.text.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if records.isEmpty {
                    ContentUnavailableView(
                        "Brak transkrypcji",
                        systemImage: "clock",
                        description: Text("Podyktowane teksty pojawią się tutaj.")
                    )
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    list
                }
            }
            .navigationTitle("Historia")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Szukaj w transkrypcjach")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Gotowe") { dismiss() }
                }
            }
        }
    }

    private var list: some View {
        List {
            ForEach(filtered) { record in
                VStack(alignment: .leading, spacing: 6) {
                    Text(record.textPreview)
                        .font(.body)
                    HStack(spacing: 8) {
                        Text(record.formattedDate)
                        Text("·")
                        Text(record.formattedDuration)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture { UIPasteboard.general.string = record.text }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        context.delete(record)
                    } label: {
                        Label("Usuń", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .leading) {
                    Button {
                        UIPasteboard.general.string = record.text
                    } label: {
                        Label("Kopiuj", systemImage: "doc.on.doc")
                    }
                    .tint(.blue)
                }
            }
        }
    }
}
```

- [ ] **Step 2: Zbuduj i sprawdź**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 50 testów.

Na urządzeniu: podyktuj dwa razy, otwórz historię ikoną zegara, sprawdź szukanie, przesuń w lewo (usuń) i w prawo (kopiuj), stuknij wpis żeby skopiować.

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "feat: historia transkrypcji z wyszukiwaniem i akcjami przesuniecia"
```

---

## Faza 4 — Back Tap

### Task 15: App Intent i wyzwalanie przez scenePhase

**Files:**
- Create: `CustomWhisperMobile/Intents/PendingDictationRequest.swift`
- Create: `CustomWhisperMobile/Intents/StartDictationIntent.swift`
- Modify: `CustomWhisperMobile/App.swift` (obsługa `scenePhase`, powiadomienia i flagi)

**Interfaces:**
- Consumes: `DictationCoordinator` z zadania 7 (metoda `toggle()`), `ModelStore` z zadania 10
- Produces: `final class PendingDictationRequest` (singleton `shared`, `static let didRequestNotification: Notification.Name`, `func markPending(now:)`, `func consume(now:) -> Bool`); `struct StartDictationIntent: AppIntent`; `struct DictationShortcuts: AppShortcutsProvider`

Dwa scenariusze, o których pierwotna wersja tego zadania milczała, a oba są
częste:

1. **Back Tap, gdy apka jest już na pierwszym planie.** Nie ma wtedy przejścia
   `scenePhase → .active`, więc flaga nie zostaje skonsumowana: teraz nie
   dzieje się nic, a przy najbliższym powrocie do apki rusza nagrywanie,
   którego nikt nie zamawiał. Intent musi więc działać od razu, gdy apka żyje.
2. **Back Tap przed pobraniem modelu.** Po zakończeniu pobierania 600 MB
   minęły minuty — ciche uruchomienie nagrywania w tym momencie to nagrywanie
   pokoju, nie dyktowanie. Flaga dostaje termin ważności, a po świeżym
   pobraniu apka zatrzymuje się na gotowym ekranie.

- [ ] **Step 1: Napisz flagę pośredniczącą**

`CustomWhisperMobile/Intents/PendingDictationRequest.swift`:

```swift
import Foundation

/// Most między App Intentem a cyklem życia sceny.
///
/// `perform()` intentu potrafi wykonać się, zanim apka jest realnie na
/// pierwszym planie, a `AVAudioSession` nie pozwoli wtedy wystartować
/// nagrywania. Intent więc tylko stawia flagę, a nagrywanie rusza dopiero
/// w `scenePhase == .active`.
final class PendingDictationRequest: @unchecked Sendable {

    static let shared = PendingDictationRequest()

    /// Ścieżka natychmiastowa: apka jest już na pierwszym planie, więc żadne
    /// przejście `scenePhase` nie nadejdzie.
    static let didRequestNotification = Notification.Name(
        "CustomWhisperMobile.didRequestDictation"
    )

    /// Zgłoszenie starsze niż to okno przepada. Bez terminu ważności flaga
    /// zapisana przed pobraniem modelu odpaliłaby nagrywanie kwadrans później,
    /// przy zupełnie innej okazji.
    private let timeToLive: TimeInterval = 20

    private let lock = NSLock()
    private var requestedAt: Date?

    private init() {}

    func markPending(now: Date = Date()) {
        lock.lock(); defer { lock.unlock() }
        requestedAt = now
    }

    /// Zwraca `true` co najwyżej raz na zgłoszenie i tylko w terminie.
    func consume(now: Date = Date()) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let requestedAt else { return false }
        self.requestedAt = nil
        return now.timeIntervalSince(requestedAt) <= timeToLive
    }
}
```

- [ ] **Step 2: Napisz intent i dostawcę skrótów**

`CustomWhisperMobile/Intents/StartDictationIntent.swift`:

```swift
import AppIntents
import UIKit

struct StartDictationIntent: AppIntent {
    static var title: LocalizedStringResource = "Dyktuj"
    static var description = IntentDescription(
        "Otwiera CustomWhisper i zaczyna nagrywanie."
    )

    /// Konieczne: mikrofonu nie da się uruchomić z tła.
    static var openAppWhenRun: Bool = true

    @MainActor
    func perform() async throws -> some IntentResult {
        PendingDictationRequest.shared.markPending()

        // Apka już na pierwszym planie: nie będzie przejścia scenePhase, więc
        // bez tego powiadomienia flaga wisiałaby do następnej aktywacji.
        if UIApplication.shared.applicationState == .active {
            NotificationCenter.default.post(
                name: PendingDictationRequest.didRequestNotification,
                object: nil
            )
        }
        return .result()
    }
}

/// Rejestruje skrót w Siri i Spotlight. Back Tapa **nie** obsługuje: tamta
/// lista bierze skróty z apki Skróty, więc wejście przez plecki telefonu
/// stawia się jednoczynnościowym skrótem (README, sekcja „Konfiguracja Back
/// Tapa"). Ten provider zostaje, bo daje „Hej Siri, dyktuj" za darmo.
struct DictationShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDictationIntent(),
            phrases: [
                "Dyktuj w \(.applicationName)",
                "Zacznij dyktowanie w \(.applicationName)"
            ],
            shortTitle: "Dyktuj",
            systemImageName: "mic.fill"
        )
    }
}
```

- [ ] **Step 3: Wepnij w cykl życia sceny**

W `CustomWhisperMobile/App.swift` dodaj właściwość otoczenia obok pozostałych
i zastąp blok `var body: some Scene` wraz z dodaniem `handleActivation()`:

```swift
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            DictationView(
                coordinator: coordinator,
                modelStore: modelStore,
                onPrepareModel: { Task { await prepareModel() } }
            )
            .task { start() }
            .onReceive(NotificationCenter.default.publisher(
                for: PendingDictationRequest.didRequestNotification
            )) { _ in
                handleActivation()
            }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                handleActivation()
            case .background:
                // Wyjście z apki finalizuje dyktowanie: migawka tekstu jest już
                // w schowku, a `stop()` dokańcza resztę w zasobie tła.
                Task { await coordinator.stop() }
            default:
                break
            }
        }
    }

    private func handleActivation() {
        guard PendingDictationRequest.shared.consume() else { return }

        let modelWasOnDisk = modelStore.modelsExistOnDisk()
        Task {
            if !modelStore.isReady {
                await prepareModel()
                // Po świeżym pobraniu 600 MB nie zaczynamy nagrywać — od
                // stuknięcia w plecki minęły minuty. Ekran jest gotowy,
                // decyzja należy do użytkownika.
                guard modelWasOnDisk else { return }
            }
            guard modelStore.isReady else { return }
            await coordinator.toggle()
        }
    }
```

- [ ] **Step 4: Zbuduj i skonfiguruj Back Tap na urządzeniu**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' build 2>&1 | tail -20
```

Zainstaluj na iPhonie z Xcode. Back Tap ustawiamy **skrótem zbudowanym w apce
Skróty** — to decyzja projektowa, nie obejście: lista Back Tapa bierze skróty z
apki Skróty, a `AppShortcutsProvider` obsługuje Siri i Spotlight. Jedno wejście,
jedna udokumentowana ścieżka:

1. Otwórz apkę **Skróty** → zakładka Skróty → **+**.
2. Dodaj akcję: wyszukaj „Dyktuj" (sekcja CustomWhisperMobile) i wybierz ją.
3. Nazwij skrót `Dyktuj` i zapisz.
4. **Ustawienia → Dostępność → Dotyk → Stuknięcie w tył → Stuknięcie dwukrotne**
   → wybierz `Dyktuj` z sekcji Skróty.

Zajrzyj przy okazji, czy „Dyktuj" widnieje na liście Back Tapa **bez** kroków
1–3. Jeśli tak, zapisz to w liście kontrolnej (zadanie 18, punkt 1a) — wtedy
README może pominąć budowanie skrótu.

- [ ] **Step 5: Sprawdź ręcznie ścieżkę docelową**

1. Otwórz WhatsApp albo Notatki, ustaw kursor w polu tekstowym.
2. Stuknij dwa razy w plecki. Apka wchodzi na wierzch i zaczyna nagrywać.
3. Powiedz dwa–trzy zdania po polsku (co najmniej ~15 s, żeby zobaczyć tekst).
4. Przesuń od dolnej krawędzi, żeby wrócić.
5. Przytrzymaj w polu tekstowym → Wklej.

Sprawdź też trzy przypadki, które łatwo przeoczyć:

- Back Tap **w trakcie** nagrywania zatrzymuje (nie startuje od nowa).
- Back Tap **gdy apka jest już na wierzchu** startuje nagrywanie od razu, a nie
  „przy następnym wejściu".
- Back Tap **przed pobraniem modelu** pokazuje bramkę pobierania i **nie**
  zaczyna nagrywać po zakończeniu pobrania.

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "feat: uruchamianie dyktowania przez Back Tap i App Intent"
```

---

## Faza 5 — hartowanie

### Task 16: Przerwania sesji audio i zmiana route'u

**Files:**
- Create: `CustomWhisperMobile/Services/AudioSessionObserver.swift`
- Modify: `CustomWhisperMobile/App.swift` (podepnij obserwator i ostrzeżenie o pamięci)

**Interfaces:**
- Consumes: `DictationCoordinator` z zadania 7
- Produces: `@MainActor final class AudioSessionObserver` z `init(onInterrupt: @escaping () async -> Void)` i `func startObserving()`

- [ ] **Step 1: Zaimplementuj obserwator**

`CustomWhisperMobile/Services/AudioSessionObserver.swift`:

```swift
import AVFoundation
import Foundation

/// Nasłuchuje zdarzeń, które przerywają nagrywanie: połączeń, alarmów, Siri
/// oraz zniknięcia wejścia audio.
///
/// Wszystkie kończą się tym samym: finalizacją bieżącego dyktowania. Bez tego
/// `AVAudioEngine` zostaje w stanie zombie i kolejne nagranie nie rusza.
@MainActor
final class AudioSessionObserver {

    private let onInterrupt: () async -> Void

    init(onInterrupt: @escaping () async -> Void) {
        self.onInterrupt = onInterrupt
    }

    func startObserving() {
        let center = NotificationCenter.default

        center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                let type = AVAudioSession.InterruptionType(rawValue: raw),
                type == .began
            else { return }
            // `.ended` świadomie ignorujemy: przerwanie = stop, nie pauza.
            Task { @MainActor in await self?.onInterrupt() }
        }

        center.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            guard
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                let reason = AVAudioSession.RouteChangeReason(rawValue: raw)
            else { return }

            // Tylko zniknięcie wejścia. `.newDeviceAvailable` NIE trafia tutaj
            // celowo: przychodzi też przy aktywacji sesji i w chwili, gdy
            // słuchawki dopiero się łączą, więc reagowanie na nie ubijało
            // dopiero rozpoczęte nagranie. Jeśli punkt 12 listy kontrolnej
            // (zadanie 18) pokaże, że wpięcie AirPodsów w trakcie psuje
            // nagrywanie, dopisz tutaj `.newDeviceAvailable` — ale dopiero po
            // takim dowodzie, nie zapobiegawczo.
            switch reason {
            case .oldDeviceUnavailable:
                Task { @MainActor in await self?.onInterrupt() }
            default:
                break
            }
        }
    }
}
```

- [ ] **Step 2: Podepnij w `App.swift`**

Dodaj `import UIKit` na górze pliku i właściwość obok pozostałych `@State`:

```swift
    @State private var sessionObserver: AudioSessionObserver?
```

W `WindowGroup` dopisz obsługę ostrzeżenia o pamięci obok istniejących
modyfikatorów (`.task { start() }` i `.onReceive` z zadania 15):

```swift
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didReceiveMemoryWarningNotification
            )) { _ in
                Task {
                    // Koordynator najpierw ratuje tekst (migawka do schowka
                    // i szkicu), potem dokańcza i zjeżdża do
                    // `.modelUnavailable` — dopiero wtedy jest co wyładować.
                    await coordinator.handleMemoryPressure()
                    if case .modelUnavailable = coordinator.state {
                        modelStore.unload()
                    }
                }
            }
```

Na końcu `start()` (zadanie 13) dopisz uruchomienie obserwatora:

```swift
        if sessionObserver == nil {
            let observer = AudioSessionObserver {
                await coordinator.stop()
            }
            observer.startObserving()
            sessionObserver = observer
        }
```

- [ ] **Step 3: Zbuduj i sprawdź na urządzeniu**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 50 testów.

Na urządzeniu: zacznij dyktować i **zadzwoń do siebie z innego telefonu**.
Odbierz. Po rozłączeniu sprawdź, że tekst wylądował w schowku i historii, oraz
że kolejne dyktowanie startuje normalnie. Potem zacznij dyktować i **wyjmij
słuchawki** — to samo powinno się stać.

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "feat: obsluga przerwan sesji audio, zniknietego wejscia i presji pamieci"
```

---

### Task 17: Zgody na mikrofon i odzyskiwanie szkicu

**Files:**
- Create: `CustomWhisperMobile/Views/PermissionGateView.swift`
- Modify: `CustomWhisperMobile/Core/DictationState.swift` (dodaj `needsMicrophone`)
- Modify: `CustomWhisperMobile/Views/DictationView.swift` (pełna wymiana pliku)
- Modify: `CustomWhisperMobile/App.swift` (przekazanie `DraftStore`)

**Interfaces:**
- Consumes: `MicrophoneTap.permissionStatus()`, `MicrophoneTap.requestPermission()`, `DraftStore` z zadania 4
- Produces: `struct PermissionGateView: View`; `DictationState.needsMicrophone: Bool`; `DictationView` przyjmuje dodatkowy parametr `drafts: DraftStoring`

- [ ] **Step 1: Napisz bramkę zgody**

`CustomWhisperMobile/Views/PermissionGateView.swift`:

```swift
import SwiftUI
import UIKit

struct PermissionGateView: View {
    let isDenied: Bool
    let onRequest: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "mic.slash")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)

            Text("Potrzebny mikrofon")
                .font(.title2.weight(.semibold))

            Text(isDenied
                 ? "Dostęp do mikrofonu jest wyłączony. Włącz go w Ustawieniach, żeby dyktować."
                 : "Bez mikrofonu nie ma dyktowania. Nagranie nigdy nie opuszcza telefonu.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            if isDenied {
                Button("Otwórz Ustawienia") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button("Zezwól na mikrofon", action: onRequest)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }
}
```

- [ ] **Step 2: Dodaj `needsMicrophone` do stanu**

Dopisz w `CustomWhisperMobile/Core/DictationState.swift`, wewnątrz enuma:

```swift
    /// Stany, w których mikrofon jest potrzebny. Bramka pobierania modelu i
    /// ekran błędu mają sens także bez zgody, więc ich nie blokujemy.
    var needsMicrophone: Bool {
        switch self {
        case .idle, .recording, .finalizing: return true
        case .modelUnavailable, .preparingModel, .error: return false
        }
    }
```

- [ ] **Step 3: Wymień `DictationView` na wersję z bramką zgody i odzyskiwaniem**

Zastąp **całą** zawartość `CustomWhisperMobile/Views/DictationView.swift`:

```swift
import AVFoundation
import SwiftUI
import UIKit

struct DictationView: View {
    let coordinator: DictationCoordinator
    let modelStore: ModelStore
    let drafts: DraftStoring
    let onPrepareModel: () -> Void

    @Environment(\.scenePhase) private var scenePhase

    @State private var showHistory = false
    @State private var showCopied = false
    @State private var permission = MicrophoneTap.permissionStatus()
    @State private var recoveredDraft: String?
    @State private var showRecovery = false

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Dyktowanie")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { showHistory = true } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                    }
                }
                .sheet(isPresented: $showHistory) { HistoryView() }
                .task {
                    if let draft = drafts.load(), !draft.isEmpty {
                        recoveredDraft = draft
                        showRecovery = true
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    // Zgoda nadana w Ustawieniach ma być widoczna od razu po
                    // powrocie, bez restartu apki.
                    if phase == .active {
                        permission = MicrophoneTap.permissionStatus()
                    }
                }
                .alert(
                    "Niedokończone dyktowanie",
                    isPresented: $showRecovery,
                    presenting: recoveredDraft
                ) { draft in
                    Button("Skopiuj") {
                        UIPasteboard.general.string = draft
                        drafts.clear()
                        recoveredDraft = nil
                    }
                    Button("Odrzuć", role: .destructive) {
                        drafts.clear()
                        recoveredDraft = nil
                    }
                } message: { draft in
                    Text("Poprzednie dyktowanie nie zostało dokończone.\n\n\(draft.prefix(160))")
                }
        }
    }

    /// Zgoda jest ortogonalna do stanu dyktowania, więc sprawdzamy ją **przed**
    /// switchem. Wciśnięcie jej jako kolejnego `case` nie działa: klauzula
    /// `where` wiąże się w Swifcie tylko z ostatnim wzorcem listy, więc
    /// `case .idle, .recording, .finalizing where permission != .granted`
    /// skompilowałoby się i zadziałało wyłącznie dla `.finalizing`.
    @ViewBuilder
    private var content: some View {
        if permission != .granted, coordinator.state.needsMicrophone {
            PermissionGateView(isDenied: permission == .denied) {
                Task {
                    _ = await MicrophoneTap.requestPermission()
                    permission = MicrophoneTap.permissionStatus()
                }
            }
        } else {
            switch coordinator.state {
            case .modelUnavailable(let needsDownload):
                gate(needsDownload: needsDownload, progress: 0,
                     isPreparing: false, errorMessage: nil)
            case .preparingModel(let progress):
                gate(needsDownload: !modelStore.modelsExistOnDisk(),
                     progress: progress, isPreparing: true, errorMessage: nil)
            case .error(let message):
                gate(needsDownload: !modelStore.modelsExistOnDisk(),
                     progress: 0, isPreparing: false, errorMessage: message)
            default:
                dictationBody
            }
        }
    }

    private func gate(
        needsDownload: Bool, progress: Double,
        isPreparing: Bool, errorMessage: String?
    ) -> some View {
        ModelGateView(
            needsDownload: needsDownload,
            progress: progress,
            isPreparing: isPreparing,
            errorMessage: errorMessage,
            showExpensiveOverride: modelStore.needsExpensiveConsent,
            onPrepare: onPrepareModel,
            onPrepareOverCellular: {
                modelStore.allowsExpensiveNetwork = true
                onPrepareModel()
            }
        )
    }

    private var dictationBody: some View {
        VStack(spacing: 0) {
            transcriptArea
            Divider()
            controls
        }
        .overlay(alignment: .top) {
            if showCopied {
                Text("Skopiowano do schowka")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: coordinator.state) { previous, current in
            guard previous == .finalizing, current == .idle,
                  !coordinator.displayText.isEmpty else { return }
            withAnimation { showCopied = true }
            Task {
                try? await Task.sleep(for: .seconds(2))
                withAnimation { showCopied = false }
            }
        }
    }

    private var transcriptArea: some View {
        ScrollView {
            if coordinator.displayText.isEmpty {
                // FluidAudio oddaje tekst całymi oknami, więc pusty ekran na
                // starcie nagrywania jest normalny — przy oknie 3 s to ~5 s.
                // Musi wyglądać na czekanie, nie na zawieszenie.
                Text(coordinator.state.isRecording
                     ? "Słucham… pierwszy fragment tekstu pojawi się po kilku sekundach mówienia."
                     : "Stuknij mikrofon albo dwa razy w plecki telefonu.")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else {
                (Text(coordinator.confirmedText).foregroundStyle(.primary)
                 + Text(coordinator.volatileText.isEmpty
                        ? "" : " " + coordinator.volatileText)
                     .foregroundStyle(.secondary))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 16) {
            if coordinator.state.isRecording {
                LevelMeter(level: coordinator.level)
                    .frame(height: 6)
                    .padding(.horizontal, 40)
            }

            Text(coordinator.state.statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                Task { await coordinator.toggle() }
            } label: {
                Image(systemName: coordinator.state.isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 30))
                    .frame(width: 78, height: 78)
                    .background(coordinator.state.isRecording ? Color.red : Color.accentColor,
                                in: Circle())
                    .foregroundStyle(.white)
            }
            .disabled(coordinator.state == .finalizing)
        }
        .padding(.vertical, 24)
    }
}

/// Prosty wskaźnik poziomu wejścia.
struct LevelMeter: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Color.accentColor)
                    // RMS mowy rzadko przekracza 0,3 — skalujemy, żeby pasek żył.
                    .frame(width: geo.size.width * CGFloat(min(level * 3, 1)))
                    .animation(.linear(duration: 0.1), value: level)
            }
        }
    }
}
```

- [ ] **Step 4: Przekaż `DraftStore` do widoku**

`App.swift` trzyma już `private let drafts = DraftStore()` (zadanie 13) i podaje
tę samą instancję koordynatorowi. Widok musi dostać ją również — inaczej alert
odzyskiwania czytałby z innego obiektu niż ten, który zapisuje szkice.

Do wywołania `DictationView` dopisz argument:

```swift
            DictationView(
                coordinator: coordinator,
                modelStore: modelStore,
                drafts: drafts,
                onPrepareModel: { Task { await prepareModel() } }
            )
```

- [ ] **Step 5: Zbuduj i sprawdź**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 50 testów.

Na urządzeniu odinstaluj apkę i zainstaluj od nowa, żeby zresetować zgody.
Sprawdź: pierwsze uruchomienie prosi o mikrofon, odmowa pokazuje ekran z
linkiem do Ustawień, a nadanie zgody w Ustawieniach i powrót do apki działa
**bez restartu**.

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "feat: brama zgody na mikrofon i odzyskiwanie niedokonczonego szkicu"
```

---

### Task 18: Lista kontrolna na urządzeniu i README

**Files:**
- Create: `README.md`
- Create: `docs/superpowers/measurements/faza-5-lista-kontrolna.md`

**Interfaces:**
- Consumes: całą apkę
- Produces: udokumentowany stan MVP

- [ ] **Step 1: Przejdź listę kontrolną na iPhonie 15**

Utwórz `docs/superpowers/measurements/faza-5-lista-kontrolna.md` i wypełnij podczas przechodzenia:

```markdown
# Faza 5 — lista kontrolna na urządzeniu

Data: <data> · iPhone 15, iOS <wersja>

| # | Scenariusz | Wynik |
|---|---|---|
| 1 | Back Tap (skrót „Dyktuj" z apki Skróty) uruchamia nagrywanie z innej apki | |
| 1a | „Hej Siri, dyktuj w CustomWhisperMobile" też uruchamia nagrywanie | |
| 2 | Back Tap przy zablokowanym ekranie (spodziewaj się żądania odblokowania) | |
| 3 | Back Tap w trakcie nagrywania zatrzymuje | |
| 4 | Back Tap gdy apka jest już na wierzchu startuje **od razu** | |
| 5 | Back Tap przed pobraniem modelu pokazuje bramkę i **nie** nagrywa po pobraniu | |
| 6 | Pierwszy tekst pojawia się po ~<X> s mówienia (okno z fazy 0 + 2 s prawego kontekstu) | |
| 7 | Wskaźnik poziomu reaguje na głos od pierwszej sekundy | |
| 8 | Tymczasowy fragment jest przygaszony, potwierdzony pełną mocą | |
| 9 | Stop przyciskiem kopiuje do schowka | |
| 10 | Swipe out kopiuje do schowka **pełny** tekst (nie tylko migawkę) | |
| 11 | Wklejenie w WhatsApp działa | |
| 12 | Odmowa zgody → ekran z linkiem do Ustawień | |
| 13 | Nadanie zgody bez restartu apki | |
| 14 | Połączenie przychodzące w trakcie → tekst ocalał, kolejne nagranie startuje | |
| 15 | Wyjęcie słuchawek w trakcie → tekst ocalał | |
| 16 | Wpięcie AirPodsów w trakcie → czy nagrywanie działa dalej? | |
| 17 | Pobranie modelu na Wi-Fi z **rosnącym** paskiem postępu | |
| 18 | Próba pobrania na komórce → wstrzymane, z „Pobierz mimo to" | |
| 19 | Przerwanie sieci w połowie pobierania → czytelny błąd, ponowienie wznawia | |
| 20 | Po błędzie apka **nie** jest zablokowana — „Pobierz/Wczytaj model" wraca do gry | |
| 21 | Dyktowanie 10 min → peak RAM w Instruments: ___ MB | |
| 22 | Historia: szukanie, kopiowanie, usuwanie | |
| 23 | Odzyskiwanie szkicu po ubiciu apki z Podglądu apek | |
| 24 | Puste nagranie nie nadpisuje schowka | |
| 25 | Drugie stuknięcie „Pobierz model" nie startuje drugiego pobierania | |

## Znalezione problemy

<lista>

## Decyzje wynikające z listy

- Punkt 10 na „nie, w schowku jest tylko migawka" → zapis do schowka z tła na
  tym iOS-ie nie działa; migawka jest jedyną ochroną i tak ma zostać.
- Punkt 16 na „nie, nagrywanie się psuje" → dopisz `.newDeviceAvailable` do
  `AudioSessionObserver` (zadanie 16, Step 1).
```

Scenariusz 23 wywołaj tak: zacznij dyktować, poczekaj aż pojawi się potwierdzony
tekst (patrz punkt 6), ubij apkę przez Podgląd apek, uruchom ponownie.

Scenariusz 18 wywołaj tak: usuń model (odinstaluj i zainstaluj apkę), wyłącz
Wi-Fi, zostaw transmisję komórkową, stuknij „Pobierz model".

- [ ] **Step 2: Napisz README**

`README.md`:

```markdown
# CustomWhisper Mobile

Lokalne dyktowanie po polsku na iPhonie. Stuknij dwa razy w plecki, mów,
wróć do swojej apki i wklej.

Nic nie opuszcza telefonu — poza jednorazowym pobraniem modelu.

## Jak działa

Back Tap uruchamia App Intent, który wynosi apkę na pierwszy plan i startuje
nagrywanie. NVIDIA Parakeet TDT v3 (CoreML, Apple Neural Engine, przez
[FluidAudio](https://github.com/FluidInference/FluidAudio)) transkrybuje
strumieniowo. Wyjście z apki finalizuje transkrypcję i wrzuca ją do schowka.

Tekst na ekranie pojawia się **oknami**, nie słowo po słowie: FluidAudio
przetwarza fragmenty o stałej długości, więc pierwszy fragment widać po kilku
sekundach mówienia. Wskaźnik poziomu działa od pierwszej sekundy — po nim widać,
że apka słucha.

## Wymagania

| | |
|---|---|
| iOS | 17.0+ |
| Urządzenie | Apple Silicon (testowane na iPhone 15) |
| Dysk | ~600 MB na model (wykluczony z backupu iCloud) |
| Sieć | Wi-Fi do jednorazowego pobrania; komórka wymaga jawnej zgody |
| Konto | Apple Developer (do sideloadu) |

## Budowanie

```bash
brew install xcodegen
xcodegen generate
open CustomWhisperMobile.xcodeproj
```

Zespół podpisujący jest w `project.yml` (`DEVELOPMENT_TEAM`), nie w interfejsie
Xcode — inaczej każde `xcodegen generate` kasowałoby ten wybór. Podepnij
iPhone'a, ⌘R.

## Konfiguracja Back Tapa

1. Apka **Skróty** → **+** → dodaj akcję „Dyktuj" → zapisz jako `Dyktuj`.
2. **Ustawienia → Dostępność → Dotyk → Stuknięcie w tył → Stuknięcie dwukrotne**
   → `Dyktuj`.

Krok 1 jest potrzebny, bo lista Back Tapa pokazuje skróty z apki Skróty. Sam
App Shortcut zarejestrowany przez apkę obsługuje Siri i Spotlight — „Hej Siri,
dyktuj w CustomWhisperMobile" działa bez żadnej konfiguracji.

## Czego tu nie ma i dlaczego

**Klawiatury.** Rozszerzenia klawiatury na iOS nie mają dostępu do mikrofonu —
Apple stwierdza to wprost w App Extension Programming Guide. Do tego mieszczą
się w ~48–60 MB, a model waży 600 MB. Apki takie jak Wispr Flow obchodzą to,
przerzucając użytkownika do apki głównej i z powrotem; iOS 26.4 popsuł nawet
ten automatyczny powrót.

**Dyktowania systemowego Apple.** SpeechAnalyzer i SFSpeechRecognizer nie
obsługują polskiego offline — polski jest na liście „Dictation", ale nie ma go
w „Dictation: On-Device".

**Nagrywania w tle.** iOS nie pozwala wystartować `AVAudioSession` do
nagrywania spoza pierwszego planu, więc apka musi wejść na wierzch.

**Licznika czasu nagrania.** Wskaźnik poziomu i status wystarczają jako oznaka
życia; drugi animowany element konkurowałby z tekstem na żywo.

## Testy

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test
```

Logika koordynatora jest testowana jednostkowo za atrapami — w tym rzeczy,
które łatwo zepsuć niewidocznie: kolejność buforów audio, kolejność „schowek
przed historią" i obecność zasobu tła wokół finalizacji. Adaptery sprzętowe
weryfikuje lista kontrolna w `docs/superpowers/measurements/`.

## Dokumentacja

- [Spec designu](docs/superpowers/specs/2026-07-30-ios-dictation-design.md)
- [Plan implementacji](docs/superpowers/plans/2026-07-30-ios-dictation.md)
- [Pomiar fazy 0](docs/superpowers/measurements/faza-0-spike.md)
```

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "docs: README i lista kontrolna weryfikacji na urzadzeniu"
```

---

## Mapa pokrycia specyfikacji

| Wymaganie ze specu | Zadanie |
|---|---|
| Dyktowanie ze streamingiem, volatile przygaszony | 1, 5, 6, 12, 13 |
| Wybór okna streamingu na podstawie pomiaru | 1, 10, 12 |
| Auto-kopiowanie po stopie (przycisk i swipe) | 5, 15 |
| Migawka schowka przed zejściem z pierwszego planu | 5, 7 |
| Zasób tła na finalizację | 3, 5, 13 |
| Uporządkowany, kopiowany strumień audio | 3, 5, 11 |
| Back Tap przez App Intent + skrót w apce Skróty | 15, 18 |
| Back Tap gdy apka już na pierwszym planie | 15 |
| Historia: lista, szukaj, kopiuj, usuń | 8, 14 |
| Szkic odzyskiwania | 4, 6, 17 |
| Pobieranie modelu z postępem, Wi-Fi domyślnie, retry | 10, 13 |
| Sprawdzenie miejsca na dysku przed pobraniem | 10 |
| Model wykluczony z backupu iCloud | 10 |
| Przerwania sesji audio i zniknięcie wejścia | 16 |
| Presja pamięci (ratunek tekstu przed inferencją) | 7, 16 |
| Zgody na mikrofon bez restartu | 11, 17 |
| Puste nagranie nie nadpisuje schowka | 7 |
| Back Tap w trakcie nagrywania = stop | 7, 15 |
| Kolejność: schowek przed rekordem | 5 |
| Wyjście ze stanu błędu | 7, 13 |
| `Transcribing` za protokołem (podmiana silnika) | 3, 12 |
| Bramka decyzyjna streaming vs batch | 1 |

## Uwagi o brzegach planu

**Pobieranie tylko po Wi-Fi** jest realizowane bramką `NWPathMonitor` przed
wywołaniem pobrania (zadanie 10), a nie konfiguracją `URLSession` — tej
FluidAudio 0.7.9 nie wystawia. Skutek: nie przerwiemy pobierania, jeśli
użytkownik przełączy się na komórkę **w trakcie**. Dopilnowanie tego wymagałoby
własnej warstwy pobierania, czyli forka biblioteki — poza MVP.

**Retry pobierania** działa przez powtórne stuknięcie przycisku w bramce:
`AsrModels.downloadAndLoad` wznawia od plików już obecnych na dysku (każdy plik
jest przenoszony z katalogu tymczasowego dopiero po pełnym pobraniu, więc na
dysku nie zostają ogryzki). Uwaga: `DownloadUtils.loadModels` po nieudanym
**wczytaniu** kasuje katalog modelu i pobiera go od nowa — to zachowanie
biblioteki, nie nasza pętla.

**Podgląd tekstu może gubić fragmenty.** FluidAudio nadpisuje hipotezę kolejnym
oknem, a my nie mamy jak odtworzyć tego, co przepadło między oknami. Źródłem
prawdy jest `finish()`; szkic odzyskiwania jest z tego samego powodu „najlepszym
staraniem", nie gwarancją.

**Licznik `elapsed`** ze specu świadomie wypada z MVP — uzasadnienie w README,
sekcja „Czego tu nie ma".
