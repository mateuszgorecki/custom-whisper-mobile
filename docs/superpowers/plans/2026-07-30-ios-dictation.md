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
- Każde zadanie kończy się commitem. Wiadomości commitów po polsku, tryb rozkazujący.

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
      Contracts.swift                      # 5 protokołów współpracowników
      DictationCoordinator.swift           # cała logika przejść
    Services/
      Clipboard.swift                      # UIPasteboard
      DraftStore.swift                     # UserDefaults
      RecordStore.swift                    # SwiftData
      ModelStore.swift                     # pobranie + wczytanie AsrModels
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
    DictationCoordinatorTests.swift
    DraftStoreTests.swift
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
- Produces: `docs/superpowers/measurements/faza-0-spike.md` z trzema liczbami (peak RAM w MB, RTF, rozmiar modelu na dysku w bajtach) oraz werdyktem `STREAMING` albo `BATCH`. Zadanie 12 czyta z niego stałą `AppConstants.expectedModelBytes`.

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

Zastąp zawartość `ContentView.swift`:

```swift
import SwiftUI
import AVFoundation
import FluidAudio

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
    @State private var peakMB: Double = 0

    var body: some View {
        ScrollView {
            Text(log).font(.system(.caption, design: .monospaced)).padding()
        }
        .safeAreaInset(edge: .bottom) {
            Button("Start pomiaru") { Task { await run() } }
                .buttonStyle(.borderedProminent).padding()
        }
    }

    func line(_ s: String) {
        log += "\n\(s)"
        print(s)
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

            let manager = StreamingAsrManager(config: .streaming)
            try await manager.start(models: models, source: .microphone)

            let url = Bundle.main.url(forResource: "probka-pl", withExtension: "wav")!
            let file = try AVAudioFile(forReading: url)
            let format = file.processingFormat
            let audioSeconds = Double(file.length) / format.sampleRate
            line("Audio: \(String(format: "%.1f", audioSeconds)) s")

            // Zbieraj update'y w tle, żeby AsyncStream się nie zapychał.
            let collector = Task {
                var confirmed = ""
                for await u in await manager.transcriptionUpdates where u.isConfirmed {
                    confirmed += u.text
                }
                return confirmed
            }

            // Karm w tempie rzeczywistym — 0,1 s audio co 0,1 s zegara.
            let chunkFrames = AVAudioFrameCount(format.sampleRate * 0.1)
            let wall = Date()
            while file.framePosition < file.length {
                guard let buf = AVAudioPCMBuffer(
                    pcmFormat: format, frameCapacity: chunkFrames
                ) else { break }
                try file.read(into: buf, frameCount: chunkFrames)
                if buf.frameLength == 0 { break }
                await manager.streamAudio(buf)
                peakMB = max(peakMB, memoryFootprintMB())
                try await Task.sleep(for: .milliseconds(100))
            }

            let finalText = try await manager.finish()
            collector.cancel()
            let elapsed = Date().timeIntervalSince(wall)

            peakMB = max(peakMB, memoryFootprintMB())
            line("---")
            line("Peak RAM: \(String(format: "%.0f", peakMB)) MB")
            line("Zegar: \(String(format: "%.1f", elapsed)) s dla \(String(format: "%.1f", audioSeconds)) s audio")
            line("Opóźnienie ponad czas rzeczywisty: \(String(format: "%.1f", elapsed - audioSeconds)) s")
            line("---")
            line("TEKST: \(finalText)")
        } catch {
            line("BŁĄD: \(error)")
        }
    }
}
```

- [ ] **Step 4: Uruchom na iPhonie 15 i zbierz liczby**

Zbuduj i uruchom **na fizycznym urządzeniu** (nie symulatorze — nie ma ANE). Pierwsze uruchomienie pobierze ~600 MB, więc bądź na Wi-Fi.

Zapisz z ekranu: peak RAM, opóźnienie ponad czas rzeczywisty, rozmiar modelu na dysku, oraz jak wygląda transkrypcja twojego polskiego.

- [ ] **Step 5: Zapisz pomiar i podejmij decyzję**

Utwórz `docs/superpowers/measurements/faza-0-spike.md`:

```markdown
# Faza 0 — pomiar na iPhone 15 (A16, 6 GB)

Data: <data>
FluidAudio 0.7.9, Parakeet TDT v3, config `.streaming`

| Metryka | Wartość |
|---|---|
| RAM na starcie | <X> MB |
| RAM po wczytaniu modelu | <X> MB |
| Peak RAM podczas streamingu | <X> MB |
| Czas wczytania modelu | <X> s |
| Opóźnienie ponad czas rzeczywisty (60 s audio) | <X> s |
| Rozmiar modelu na dysku | <X> bajtów |

## Jakość polskiego

<wklej transkrypcję i oceń: ile błędów, czy interpunkcja jest sensowna>

## WERDYKT: STREAMING | BATCH
```

**Kryteria decyzji — zastosuj dosłownie:**

- Peak RAM **< 1500 MB** *i* opóźnienie **< 5 s** na 60 s audio → **STREAMING**, realizuj plan bez zmian.
- Peak RAM ≥ 1500 MB **lub** opóźnienie ≥ 5 s → **BATCH**. Zatrzymaj się i zgłoś użytkownikowi: zadania 3, 11 i 13 wymagają przeróbki (`Transcribing` bez `updates`, `DictationView` bez tekstu na żywo). Reszta planu zostaje.
- Transkrypcja polskiego jest niezdatna do użytku (błędy w ponad ~1 słowie na 5) → zatrzymaj się niezależnie od wydajności i zgłoś użytkownikowi; kandydatem jest WhisperKit.

- [ ] **Step 6: Commit**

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

```yaml
name: CustomWhisperMobile
options:
  bundleIdPrefix: com.customwhisper.mobile
  deploymentTarget:
    iOS: "17.0"
  xcodeVersion: "16.0"
  createIntermediateGroups: true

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
        GENERATE_INFOPLIST_FILE: true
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
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -30
```

Oczekiwane: błąd kompilacji `cannot find 'DictationState' in scope`.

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
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 3 testy zdane.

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
- Produces: `TranscriptUpdate(text: String, isConfirmed: Bool)`; protokoły `AudioTapping`, `Transcribing`, `ClipboardWriting`, `DraftStoring`, `RecordStoring`; atrapy `FakeTap`, `FakeTranscriber`, `FakeClipboard`, `FakeDraftStore`, `FakeRecordStore` oraz `CallLog` (klasa rejestrująca kolejność wywołań przez `append(_:)` i wystawiająca `entries: [String]`).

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
@MainActor
protocol AudioTapping: AnyObject {
    var onBuffer: ((AVAudioPCMBuffer) -> Void)? { get set }
    var onLevel: ((Float) -> Void)? { get set }
    func start() throws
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

protocol RecordStoring: AnyObject {
    func save(text: String, audioDuration: TimeInterval)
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

@MainActor
final class FakeTap: AudioTapping {
    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onLevel: ((Float) -> Void)?

    let log: CallLog
    var startError: Error?
    private(set) var isRunning = false

    init(log: CallLog = CallLog()) { self.log = log }

    func start() throws {
        if let startError { throw startError }
        isRunning = true
        log.append("tap.start")
    }

    func stop() {
        isRunning = false
        log.append("tap.stop")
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
    private(set) var streamedBuffers = 0

    private let (stream, continuation) = AsyncStream<TranscriptUpdate>.makeStream()

    init(log: CallLog = CallLog()) { self.log = log }

    var updates: AsyncStream<TranscriptUpdate> {
        get async { stream }
    }

    func start() async throws { log.append("asr.start") }

    func stream(_ buffer: AVAudioPCMBuffer) async {
        streamedBuffers += 1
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

final class FakeRecordStore: RecordStoring {
    let log: CallLog
    private(set) var saved: [(text: String, duration: TimeInterval)] = []

    init(log: CallLog = CallLog()) { self.log = log }

    func save(text: String, audioDuration: TimeInterval) {
        saved.append((text, audioDuration))
        log.append("record.save")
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
- Produces: `@Observable @MainActor final class DictationCoordinator` z `init(tap:transcriber:clipboard:drafts:records:now:)` (`now: @escaping () -> Date = Date.init`), właściwościami `state`, `confirmedText`, `volatileText`, `level`, `displayText` oraz metodami `markModelReady()`, `markModelUnavailable(needsDownload:)`, `start() async`, `stop() async`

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
        let log: CallLog
    }

    static func makeRig() -> Rig {
        let log = CallLog()
        let tap = FakeTap(log: log)
        let asr = FakeTranscriber(log: log)
        let clipboard = FakeClipboard(log: log)
        let drafts = FakeDraftStore(log: log)
        let records = FakeRecordStore(log: log)
        let coordinator = DictationCoordinator(
            tap: tap, transcriber: asr, clipboard: clipboard,
            drafts: drafts, records: records
        )
        return Rig(coordinator: coordinator, tap: tap, asr: asr,
                   clipboard: clipboard, drafts: drafts, records: records, log: log)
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

        rig.tap.onBuffer?(FakeTap.makeBuffer())
        rig.tap.onBuffer?(FakeTap.makeBuffer())
        try await Task.sleep(for: .milliseconds(50))

        #expect(rig.asr.streamedBuffers == 2)
    }

    @Test("poziom z mikrofonu ląduje w stanie")
    func levelIsPublished() async {
        let rig = Self.makeRig()
        rig.coordinator.markModelReady()
        await rig.coordinator.start()

        rig.tap.onLevel?(0.42)

        #expect(abs(rig.coordinator.level - 0.42) < 0.001)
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

    var displayText: String { confirmedText + volatileText }

    private let tap: AudioTapping
    private let transcriber: Transcribing
    private let clipboard: ClipboardWriting
    private let drafts: DraftStoring
    private let records: RecordStoring
    private let now: () -> Date

    private var updatePump: Task<Void, Never>?
    private var startedAt: Date?

    init(
        tap: AudioTapping,
        transcriber: Transcribing,
        clipboard: ClipboardWriting,
        drafts: DraftStoring,
        records: RecordStoring,
        now: @escaping () -> Date = Date.init
    ) {
        self.tap = tap
        self.transcriber = transcriber
        self.clipboard = clipboard
        self.drafts = drafts
        self.records = records
        self.now = now
    }

    // MARK: - Gotowość modelu

    func markModelReady() {
        guard case .modelUnavailable = state else { return }
        state = .idle
    }

    func markModelUnavailable(needsDownload: Bool) {
        state = .modelUnavailable(needsDownload: needsDownload)
    }

    // MARK: - Cykl dyktowania

    func start() async {
        guard state == .idle else { return }

        confirmedText = ""
        volatileText = ""
        level = 0

        do {
            try await transcriber.start()
            wireTap()
            try tap.start()
        } catch {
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

        tap.stop()
        updatePump?.cancel()
        updatePump = nil

        let duration = startedAt.map { now().timeIntervalSince($0) } ?? 0
        startedAt = nil

        let text: String
        do {
            text = try await transcriber.finish()
        } catch {
            state = .error(error.localizedDescription)
            return
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Pusty wynik nie nadpisuje schowka i nie zaśmieca historii.
        guard !trimmed.isEmpty else {
            drafts.clear()
            state = .idle
            return
        }

        // Kolejność jest częścią kontraktu: użytkownik już wraca do docelowej
        // apki, więc schowek ma pierwszeństwo przed trwałym zapisem.
        clipboard.write(trimmed)
        records.save(text: trimmed, audioDuration: duration)
        drafts.clear()

        confirmedText = trimmed
        volatileText = ""
        state = .idle
    }

    // MARK: - Prywatne

    private func wireTap() {
        tap.onBuffer = { [weak self] buffer in
            guard let self else { return }
            Task { await self.transcriber.stream(buffer) }
        }
        tap.onLevel = { [weak self] value in
            self?.level = value
        }
    }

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
        if update.isConfirmed {
            confirmedText += update.text
            volatileText = ""
            drafts.save(confirmedText)
        } else {
            volatileText = update.text
        }
    }
}
```

- [ ] **Step 4: Uruchom testy — mają przejść**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 17 testów.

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

        #expect(rig.coordinator.confirmedText == "Dzień dobry. ")
        #expect(rig.coordinator.volatileText == "")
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
        #expect(rig.drafts.stored == "Pierwsze. ")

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

Oczekiwane: `TEST SUCCEEDED`, 24 testy. Jeśli któryś failuje, popraw `apply(_:)` albo `start()` w `DictationCoordinator.swift` — testy opisują zamierzone zachowanie.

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
- Produces: `func toggle() async` (start gdy `.idle`, stop gdy `.recording`, nic w pozostałych stanach); `func handleMemoryPressure() async` (finalizuje gdy `.recording`, w przeciwnym razie ustawia `.modelUnavailable(needsDownload: false)` gdy `.idle`)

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

    @Test("ostrzeżenie o pamięci podczas nagrywania finalizuje i ratuje tekst")
    func memoryPressureWhileRecordingFinalizes() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finalText = "uratowane"

        await rig.coordinator.start()
        await rig.coordinator.handleMemoryPressure()

        #expect(rig.clipboard.written == ["uratowane"])
        #expect(rig.coordinator.state == .idle)
    }

    @Test("ostrzeżenie o pamięci w bezczynności wyładowuje model bez pobierania")
    func memoryPressureWhileIdleUnloadsModel() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()

        await rig.coordinator.handleMemoryPressure()

        #expect(rig.coordinator.state == .modelUnavailable(needsDownload: false))
    }

    @Test("błąd startu silnika ląduje w stanie błędu i nie uruchamia mikrofonu")
    func transcriberStartFailure() async {
        let log = CallLog()
        let tap = FakeTap(log: log)
        tap.startError = DummyError()
        let asr = FakeTranscriber(log: log)
        let coordinator = DictationCoordinator(
            tap: tap, transcriber: asr, clipboard: FakeClipboard(log: log),
            drafts: FakeDraftStore(log: log), records: FakeRecordStore(log: log)
        )
        coordinator.markModelReady()

        await coordinator.start()

        #expect(coordinator.state == .error("silnik padł"))
        #expect(!tap.isRunning)
    }

    @Test("błąd finalizacji ląduje w stanie błędu")
    func finishFailure() async {
        let rig = DictationCoordinatorStartStopTests.makeRig()
        rig.coordinator.markModelReady()
        rig.asr.finishError = DummyError()

        await rig.coordinator.start()
        await rig.coordinator.stop()

        #expect(rig.coordinator.state == .error("silnik padł"))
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
            records: records,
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
    /// wczytany model, więc najpierw ratujemy tekst.
    func handleMemoryPressure() async {
        if state == .recording {
            await stop()
        } else if state == .idle {
            state = .modelUnavailable(needsDownload: false)
        }
    }
```

- [ ] **Step 4: Uruchom testy — mają przejść**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 33 testy.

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
@MainActor
final class RecordStore: RecordStoring {

    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    nonisolated func save(text: String, audioDuration: TimeInterval) {
        Task { @MainActor in
            context.insert(
                TranscriptionRecord(text: text, audioDuration: audioDuration)
            )
            try? context.save()
        }
    }
}
```

- [ ] **Step 5: Uruchom testy — mają przejść**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 39 testów.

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

Oczekiwane: `TEST SUCCEEDED`, 39 testów.

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "feat: zapis do schowka systemowego"
```

---

### Task 10: ModelStore — pobranie i wczytanie modelu

**Files:**
- Create: `CustomWhisperMobile/Services/ModelStore.swift`
- Create: `CustomWhisperMobile/Core/AppConstants.swift`

**Interfaces:**
- Consumes: FluidAudio `AsrModels`, `AsrModelVersion`
- Produces: `@Observable @MainActor final class ModelStore` z `var progress: Double`, `var isReady: Bool`, `private(set) var models: AsrModels?`, `func modelsExistOnDisk() -> Bool`, `func prepare() async throws`, `func unload()`; `enum AppConstants` ze stałą `expectedModelBytes: Int64`

- [ ] **Step 1: Zapisz stałą rozmiaru modelu**

Odczytaj rozmiar z `docs/superpowers/measurements/faza-0-spike.md` (zadanie 1, krok 5) i wstaw poniżej.

`CustomWhisperMobile/Core/AppConstants.swift`:

```swift
import Foundation

enum AppConstants {
    /// Rozmiar Parakeet TDT v3 na dysku, zmierzony w fazie 0 na iPhonie 15.
    /// Używany wyłącznie do oszacowania postępu pobierania — FluidAudio 0.7.9
    /// nie wystawia postępu przez publiczne API `AsrModels`.
    /// PODMIEŃ na wartość z docs/superpowers/measurements/faza-0-spike.md.
    static let expectedModelBytes: Int64 = 600_000_000
}
```

- [ ] **Step 2: Zaimplementuj magazyn modelu**

`CustomWhisperMobile/Services/ModelStore.swift`:

```swift
import Foundation
import Observation
import FluidAudio

/// Pobiera i wczytuje Parakeet TDT v3.
///
/// FluidAudio 0.7.9 nie wystawia postępu pobierania — `DownloadUtils.ProgressHandler`
/// istnieje, ale jest prywatny i tylko loguje. Postęp szacujemy więc, odpytując
/// rozmiar katalogu docelowego co 0,5 s i dzieląc przez zmierzoną stałą.
@Observable
@MainActor
final class ModelStore {

    private(set) var models: AsrModels?
    private(set) var progress: Double = 0

    var isReady: Bool { models != nil }

    private var pollTask: Task<Void, Never>?

    private var cacheDirectory: URL {
        AsrModels.defaultCacheDirectory(for: .v3)
    }

    func modelsExistOnDisk() -> Bool {
        AsrModels.modelsExist(at: cacheDirectory, version: .v3)
    }

    func prepare() async throws {
        guard models == nil else { return }

        // Pliki już na dysku: wczytanie z dysku jest szybkie, pokazujemy
        // nieokreślony postęp zamiast fałszywego paska.
        let alreadyDownloaded = modelsExistOnDisk()
        progress = alreadyDownloaded ? 0 : 0.01

        if !alreadyDownloaded {
            startPollingProgress()
        }

        defer {
            pollTask?.cancel()
            pollTask = nil
        }

        models = try await AsrModels.downloadAndLoad(version: .v3)
        progress = 1
    }

    func unload() {
        models = nil
        progress = 0
    }

    private func startPollingProgress() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                let bytes = Self.directorySize(self.cacheDirectory)
                let fraction = Double(bytes) / Double(AppConstants.expectedModelBytes)
                // Zatrzymaj się na 0,99 — jedynkę stawia dopiero udane wczytanie.
                self.progress = min(max(fraction, 0.01), 0.99)
            }
        }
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

- [ ] **Step 3: Potwierdź kompilację**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 39 testów.

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "feat: pobieranie i wczytywanie modelu Parakeet v3 z szacowanym postepem"
```

---

### Task 11: MicrophoneTap

**Files:**
- Create: `CustomWhisperMobile/Services/MicrophoneTap.swift`

**Interfaces:**
- Consumes: `AudioTapping` z zadania 3
- Produces: `@MainActor final class MicrophoneTap: AudioTapping`; `enum MicrophoneError: LocalizedError` z przypadkami `permissionDenied`, `noInput`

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
/// Nie konwertuje formatu — `StreamingAsrManager.streamAudio` robi to sam
/// (`AudioConverter` w środku FluidAudio). Bufory idą surowe, w natywnym
/// formacie sprzętu.
@MainActor
final class MicrophoneTap: AudioTapping {

    var onBuffer: ((AVAudioPCMBuffer) -> Void)?
    var onLevel: ((Float) -> Void)?

    private var engine: AVAudioEngine?

    static func permissionStatus() -> AVAudioApplication.recordPermission {
        AVAudioApplication.shared.recordPermission
    }

    static func requestPermission() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    func start() throws {
        guard engine == nil else { return }
        guard Self.permissionStatus() == .granted else {
            throw MicrophoneError.permissionDenied
        }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: [.duckOthers])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw MicrophoneError.noInput }

        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            let level = Self.rms(of: buffer)
            Task { @MainActor in
                self.onBuffer?(buffer)
                self.onLevel?(level)
            }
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
        onLevel?(0)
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

Oczekiwane: `TEST SUCCEEDED`, 39 testów.

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "feat: tap mikrofonu z sesja audio iOS"
```

---

### Task 12: StreamingTranscriber

**Files:**
- Create: `CustomWhisperMobile/Services/StreamingTranscriber.swift`

**Interfaces:**
- Consumes: `Transcribing` z zadania 3, `ModelStore` z zadania 10, FluidAudio `StreamingAsrManager`
- Produces: `final class StreamingTranscriber: Transcribing` z `init(modelProvider: @escaping @Sendable () async -> AsrModels?)`; `enum TranscriberError: LocalizedError` z przypadkiem `modelNotLoaded`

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
    private var manager: StreamingAsrManager?

    init(modelProvider: @escaping @Sendable () async -> AsrModels?) {
        self.modelProvider = modelProvider
    }

    func start() async throws {
        guard let models = await modelProvider() else {
            throw TranscriberError.modelNotLoaded
        }
        let manager = StreamingAsrManager(config: .streaming)
        try await manager.start(models: models, source: .microphone)
        self.manager = manager
    }

    func stream(_ buffer: AVAudioPCMBuffer) async {
        await manager?.streamAudio(buffer)
    }

    var updates: AsyncStream<TranscriptUpdate> {
        get async {
            guard let manager else {
                return AsyncStream { $0.finish() }
            }
            let source = await manager.transcriptionUpdates
            return AsyncStream { continuation in
                let task = Task {
                    for await update in source {
                        continuation.yield(
                            TranscriptUpdate(
                                text: update.text,
                                isConfirmed: update.isConfirmed
                            )
                        )
                    }
                    continuation.finish()
                }
                continuation.onTermination = { _ in task.cancel() }
            }
        }
    }

    func finish() async throws -> String {
        guard let manager else { return "" }
        let text = try await manager.finish()
        self.manager = nil
        return text
    }

    func cancel() async {
        await manager?.cancel()
        manager = nil
    }
}
```

- [ ] **Step 2: Potwierdź kompilację**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 39 testów.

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
- Modify: `CustomWhisperMobile/App.swift` (pełne złożenie zależności)

**Interfaces:**
- Consumes: `DictationCoordinator`, `ModelStore`, wszystkie adaptery z fazy 2
- Produces: `struct DictationView: View`, `struct ModelGateView: View`; `App.swift` buduje graf zależności i wystawia `coordinator` oraz `modelStore` przez `@State`

- [ ] **Step 1: Napisz bramkę modelu**

`CustomWhisperMobile/Views/ModelGateView.swift`:

```swift
import SwiftUI

/// Ekran zastępczy na czas pobierania lub wczytywania modelu.
struct ModelGateView: View {
    let needsDownload: Bool
    let progress: Double
    let isPreparing: Bool
    let errorMessage: String?
    let onPrepare: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: needsDownload ? "arrow.down.circle" : "cpu")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)

            Text(needsDownload ? "Model do pobrania" : "Model do wczytania")
                .font(.title2.weight(.semibold))

            Text(needsDownload
                 ? "Parakeet v3 zajmuje około 600 MB. Pobierz go raz — potem wszystko dzieje się offline."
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
        }
    }
}
```

- [ ] **Step 2: Napisz ekran dyktowania**

`CustomWhisperMobile/Views/DictationView.swift`:

```swift
import SwiftUI

struct DictationView: View {
    @Bindable var coordinator: DictationCoordinator
    let modelStore: ModelStore
    let onPrepareModel: () -> Void

    @State private var showHistory = false
    @State private var showCopied = false

    var body: some View {
        NavigationStack {
            Group {
                switch coordinator.state {
                case .modelUnavailable(let needsDownload):
                    ModelGateView(
                        needsDownload: needsDownload,
                        progress: modelStore.progress,
                        isPreparing: false,
                        errorMessage: nil,
                        onPrepare: onPrepareModel
                    )
                case .preparingModel(let progress):
                    ModelGateView(
                        needsDownload: !modelStore.modelsExistOnDisk(),
                        progress: progress,
                        isPreparing: true,
                        errorMessage: nil,
                        onPrepare: {}
                    )
                case .error(let message):
                    ModelGateView(
                        needsDownload: !modelStore.modelsExistOnDisk(),
                        progress: 0,
                        isPreparing: false,
                        errorMessage: message,
                        onPrepare: onPrepareModel
                    )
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
                Text(coordinator.state.isRecording
                     ? "Słucham…"
                     : "Stuknij mikrofon albo dwa razy w plecki telefonu.")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else {
                // Potwierdzony tekst pełną mocą, tymczasowy przygaszony —
                // widać, który fragment może się jeszcze zmienić.
                (Text(coordinator.confirmedText).foregroundStyle(.primary)
                 + Text(coordinator.volatileText).foregroundStyle(.secondary))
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

- [ ] **Step 3: Złóż zależności w `App.swift`**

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

    // @MainActor jest konieczne: ModelStore, MicrophoneTap, DictationCoordinator
    // i RecordStore są izolowane do głównego aktora, a domyślny init struktury
    // App nie jest. Bez tej adnotacji kod nie przejdzie kontroli współbieżności.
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
            records: RecordStore(context: container.mainContext)
        ))
    }

    var body: some Scene {
        WindowGroup {
            DictationView(
                coordinator: coordinator,
                modelStore: modelStore,
                onPrepareModel: { Task { await prepareModel() } }
            )
            .task { syncModelState() }
        }
        .modelContainer(container)
    }

    private func syncModelState() {
        guard !modelStore.isReady else { return }
        coordinator.markModelUnavailable(
            needsDownload: !modelStore.modelsExistOnDisk()
        )
    }

    private func prepareModel() async {
        do {
            try await modelStore.prepare()
            coordinator.markModelReady()
        } catch {
            coordinator.markModelUnavailable(
                needsDownload: !modelStore.modelsExistOnDisk()
            )
        }
    }
}
```

- [ ] **Step 4: Zbuduj i uruchom na urządzeniu**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' build 2>&1 | tail -20
```

`DictationView` odwołuje się do `HistoryView`, która powstaje dopiero w zadaniu 14.
**Przed uruchomieniem budowania** utwórz zaślepkę `CustomWhisperMobile/Views/HistoryView.swift`:

```swift
import SwiftUI

struct HistoryView: View {
    var body: some View { Text("Historia") }
}
```

Oczekiwane: `BUILD SUCCEEDED`.

Następnie uruchom na fizycznym iPhonie 15 z Xcode (⌘R) i sprawdź ręcznie: pobranie modelu pokazuje pasek postępu, przycisk mikrofonu startuje nagrywanie, tekst pojawia się na żywo, stop kopiuje i pokazuje pigułkę „Skopiowano".

- [ ] **Step 5: Commit**

```bash
git add -A
git commit -m "feat: ekran dyktowania z tekstem na zywo i brama modelu"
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

Oczekiwane: `TEST SUCCEEDED`, 39 testów.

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
- Modify: `CustomWhisperMobile/App.swift` (obsługa `scenePhase` i flagi)

**Interfaces:**
- Consumes: `DictationCoordinator` z zadania 7 (metoda `toggle()`)
- Produces: `final class PendingDictationRequest` (singleton `shared`, `var isPending: Bool`, `func consume() -> Bool`); `struct StartDictationIntent: AppIntent`; `struct DictationShortcuts: AppShortcutsProvider`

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

    private let lock = NSLock()
    private var pending = false

    private init() {}

    func markPending() {
        lock.lock(); defer { lock.unlock() }
        pending = true
    }

    /// Zwraca `true` dokładnie raz na każde zgłoszenie.
    func consume() -> Bool {
        lock.lock(); defer { lock.unlock() }
        defer { pending = false }
        return pending
    }
}
```

- [ ] **Step 2: Napisz intent i dostawcę skrótów**

`CustomWhisperMobile/Intents/StartDictationIntent.swift`:

```swift
import AppIntents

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
        return .result()
    }
}

/// Rejestruje skrót automatycznie, żeby „Dyktuj" pojawiło się na liście
/// Back Tapa bez ręcznego budowania czegokolwiek w apce Skróty.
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

W `CustomWhisperMobile/App.swift` dodaj import i obserwację fazy sceny. Zastąp blok `var body: some Scene`:

```swift
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            DictationView(
                coordinator: coordinator,
                modelStore: modelStore,
                onPrepareModel: { Task { await prepareModel() } }
            )
            .task { syncModelState() }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                handleActivation()
            case .background:
                // Wyjście z apki finalizuje dyktowanie: tekst ląduje w schowku,
                // zanim użytkownik zdąży wrócić do docelowej apki.
                Task { await coordinator.stop() }
            default:
                break
            }
        }
    }

    private func handleActivation() {
        guard PendingDictationRequest.shared.consume() else { return }
        Task {
            if !modelStore.isReady {
                await prepareModel()
            }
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

Zainstaluj na iPhonie z Xcode. Następnie na telefonie: **Ustawienia → Dostępność → Dotyk → Stuknięcie w tył → Stuknięcie dwukrotne → Dyktuj** (pozycja pojawia się w sekcji Skróty).

- [ ] **Step 5: Sprawdź ręcznie ścieżkę docelową**

1. Otwórz WhatsApp albo Notatki, ustaw kursor w polu tekstowym.
2. Stuknij dwa razy w plecki. Apka wchodzi na wierzch i zaczyna nagrywać.
3. Powiedz zdanie po polsku, obserwuj tekst.
4. Przesuń od dolnej krawędzi, żeby wrócić.
5. Przytrzymaj w polu tekstowym → Wklej.

Sprawdź też: Back Tap **w trakcie** nagrywania zatrzymuje (nie startuje od nowa), a Back Tap przed pobraniem modelu pokazuje bramkę zamiast nic nie robić.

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
- Modify: `CustomWhisperMobile/App.swift` (podepnij obserwator)

**Interfaces:**
- Consumes: `DictationCoordinator` z zadania 7
- Produces: `@MainActor final class AudioSessionObserver` z `init(onInterrupt: @escaping () async -> Void)` i `func startObserving()`

- [ ] **Step 1: Zaimplementuj obserwator**

`CustomWhisperMobile/Services/AudioSessionObserver.swift`:

```swift
import AVFoundation
import Foundation
import UIKit

/// Nasłuchuje zdarzeń, które przerywają nagrywanie: połączeń, alarmów, Siri
/// oraz wpięcia lub wypięcia słuchawek.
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
            // Tylko realne zmiany sprzętu — ignorujemy szum przy starcie sesji.
            switch reason {
            case .oldDeviceUnavailable, .newDeviceAvailable:
                Task { @MainActor in await self?.onInterrupt() }
            default:
                break
            }
        }
    }
}
```

- [ ] **Step 2: Podepnij w `App.swift`**

Dodaj właściwość obok pozostałych `@State`:

```swift
    @State private var sessionObserver: AudioSessionObserver?
```

W `WindowGroup`, zamień `.task { syncModelState() }` na:

```swift
            .task {
                syncModelState()
                if sessionObserver == nil {
                    let observer = AudioSessionObserver {
                        await coordinator.stop()
                    }
                    observer.startObserving()
                    sessionObserver = observer
                }
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didReceiveMemoryWarningNotification
            )) { _ in
                Task {
                    await coordinator.handleMemoryPressure()
                    if case .modelUnavailable = coordinator.state {
                        modelStore.unload()
                    }
                }
            }
```

Dodaj `import UIKit` na górze pliku.

- [ ] **Step 3: Zbuduj i sprawdź na urządzeniu**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 39 testów.

Na urządzeniu: zacznij dyktować i **zadzwoń do siebie z innego telefonu**. Odbierz. Po rozłączeniu sprawdź, że tekst wylądował w schowku i historii, oraz że kolejne dyktowanie startuje normalnie.

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "feat: obsluga przerwan sesji audio, zmiany route i presji pamieci"
```

---

### Task 17: Zgody na mikrofon i odzyskiwanie szkicu

**Files:**
- Create: `CustomWhisperMobile/Views/PermissionGateView.swift`
- Modify: `CustomWhisperMobile/Views/DictationView.swift` (bramka zgody + alert odzyskiwania)
- Modify: `CustomWhisperMobile/App.swift` (przekazanie `DraftStore`)

**Interfaces:**
- Consumes: `MicrophoneTap.permissionStatus()`, `MicrophoneTap.requestPermission()`, `DraftStore` z zadania 4
- Produces: `struct PermissionGateView: View`; `DictationView` przyjmuje dodatkowy parametr `drafts: DraftStoring`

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

- [ ] **Step 2: Wepnij bramkę i odzyskiwanie w `DictationView`**

W `CustomWhisperMobile/Views/DictationView.swift` dodaj `import AVFoundation` oraz nowe właściwości i stan po istniejących:

```swift
    let drafts: DraftStoring

    @State private var permission = MicrophoneTap.permissionStatus()
    @State private var recoveredDraft: String?
    @State private var showRecovery = false
```

Zgody **nie** wstawiaj jako kolejnego `case` w `switch coordinator.state`. Klauzula
`where` w Swifcie wiąże się tylko z ostatnim wzorcem listy, więc zapis
`case .idle, .recording, .finalizing where permission != .granted` skompilowałby
się i zadziałał wyłącznie dla `.finalizing`. Bramka zgody jest ortogonalna do
stanu dyktowania — sprawdź ją **przed** switchem.

Owiń istniejący `Group { switch … }` warunkiem. Zastąp otwarcie `Group {`:

```swift
            Group {
                if permission != .granted, coordinator.state.needsMicrophone {
                    PermissionGateView(isDenied: permission == .denied) {
                        Task {
                            _ = await MicrophoneTap.requestPermission()
                            permission = MicrophoneTap.permissionStatus()
                        }
                    }
                } else {
                    switch coordinator.state {
```

i domknij nawiasy po ostatnim `case` switcha (przed `}` zamykającym `Group`):

```swift
                    }
                }
            }
```

Dodaj brakującą właściwość do `CustomWhisperMobile/Core/DictationState.swift`:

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

Do `NavigationStack` dołóż modyfikatory obok `.sheet`:

```swift
            .task {
                if let draft = drafts.load(), !draft.isEmpty {
                    recoveredDraft = draft
                    showRecovery = true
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
```

- [ ] **Step 3: Przekaż `DraftStore` do widoku**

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

- [ ] **Step 4: Zbuduj i sprawdź**

```bash
xcodegen generate
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test 2>&1 | tail -20
```

Oczekiwane: `TEST SUCCEEDED`, 39 testów.

Na urządzeniu odinstaluj apkę i zainstaluj od nowa, żeby zresetować zgody. Sprawdź: pierwsze uruchomienie prosi o mikrofon, odmowa pokazuje ekran z linkiem do Ustawień, nadanie zgody w Ustawieniach i powrót do apki działa **bez restartu**.

- [ ] **Step 5: Commit**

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
| 1 | Back Tap z innej apki uruchamia nagrywanie | |
| 2 | Back Tap przy zablokowanym ekranie | |
| 3 | Back Tap w trakcie nagrywania zatrzymuje | |
| 4 | Back Tap przed pobraniem modelu pokazuje bramkę | |
| 5 | Tekst pojawia się na żywo, tymczasowy przygaszony | |
| 6 | Stop przyciskiem kopiuje do schowka | |
| 7 | Swipe out kopiuje do schowka | |
| 8 | Wklejenie w WhatsApp działa | |
| 9 | Odmowa zgody → ekran z linkiem do Ustawień | |
| 10 | Nadanie zgody bez restartu apki | |
| 11 | Połączenie przychodzące w trakcie → tekst ocalał | |
| 12 | Wpięcie AirPodsów w trakcie → tekst ocalał | |
| 13 | Pobranie modelu na Wi-Fi z paskiem postępu | |
| 14 | Przerwanie sieci w połowie pobierania → czytelny błąd | |
| 15 | Dyktowanie 10 min → peak RAM w Instruments: ___ MB | |
| 16 | Historia: szukanie, kopiowanie, usuwanie | |
| 17 | Odzyskiwanie szkicu po ubiciu apki z Podglądu apek | |
| 18 | Puste nagranie nie nadpisuje schowka | |

## Znalezione problemy

<lista>
```

Scenariusz 17 wywołaj tak: zacznij dyktować, poczekaj aż pojawi się potwierdzony tekst (~15 s), ubij apkę przez Podgląd apek, uruchom ponownie.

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
strumieniowo — tekst rośnie na ekranie w trakcie mówienia. Wyjście z apki
finalizuje transkrypcję i wrzuca ją do schowka.

## Wymagania

| | |
|---|---|
| iOS | 17.0+ |
| Urządzenie | Apple Silicon (testowane na iPhone 15) |
| Dysk | ~600 MB na model |
| Konto | Apple Developer (do sideloadu) |

## Budowanie

```bash
brew install xcodegen
xcodegen generate
open CustomWhisperMobile.xcodeproj
```

Wybierz swój zespół w Signing & Capabilities, podepnij iPhone'a, ⌘R.

## Konfiguracja Back Tapa

Ustawienia → Dostępność → Dotyk → Stuknięcie w tył → Stuknięcie dwukrotne →
**Dyktuj**.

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

## Testy

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 15' test
```

Logika koordynatora jest testowana jednostkowo za atrapami. Adaptery sprzętowe
weryfikuje lista kontrolna w `docs/superpowers/measurements/`.

## Dokumentacja

- [Spec designu](docs/superpowers/specs/2026-07-30-ios-dictation-design.md)
- [Plan implementacji](docs/superpowers/plans/2026-07-30-ios-dictation.md)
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
| Auto-kopiowanie po stopie (przycisk i swipe) | 5, 15 |
| Back Tap przez App Intent + AppShortcutsProvider | 15 |
| Historia: lista, szukaj, kopiuj, usuń | 8, 14 |
| Szkic odzyskiwania | 4, 6, 17 |
| Pobieranie modelu z postępem, Wi-Fi, retry | 10, 13 |
| Przerwania sesji audio i zmiana route'u | 16 |
| Presja pamięci | 7, 16 |
| Zgody na mikrofon bez restartu | 11, 17 |
| Puste nagranie nie nadpisuje schowka | 7 |
| Back Tap w trakcie nagrywania = stop | 7, 15 |
| Kolejność: schowek przed rekordem | 5 |
| `Transcribing` za protokołem (podmiana silnika) | 3, 12 |
| Bramka decyzyjna streaming vs batch | 1 |

## Uwagi o brzegach planu

**Pobieranie tylko po Wi-Fi.** Spec obiecuje domyślne ograniczenie do Wi-Fi.
FluidAudio 0.7.9 nie wystawia konfiguracji `URLSession`, więc twardego
wymuszenia nie da się zrobić bez forka. Zadanie 13 realizuje to jako ostrzeżenie
w treści bramki („około 600 MB"), a nie jako blokadę. Jeśli po fazie 5 okaże
się to niewystarczające, dołożymy sprawdzenie `NWPathMonitor` przed startem
pobierania — to osobne, małe zadanie poza MVP.

**Retry pobierania.** Realizowane przez powtórne stuknięcie przycisku w bramce:
`AsrModels.downloadAndLoad` wznawia od plików już obecnych na dysku.
