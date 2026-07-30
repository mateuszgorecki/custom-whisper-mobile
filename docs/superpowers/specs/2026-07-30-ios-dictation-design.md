# CustomWhisper Mobile — lokalne dyktowanie po polsku na iOS

Data: 2026-07-30
Status: zaakceptowany, gotowy do planu implementacji

## Cel

Natywna apka iOS do dyktowania po polsku, działająca w pełni lokalnie. Tekst
trafia do schowka, żeby dało się go wkleić w dowolnej innej apce — WhatsApp,
Slack, mail, Safari.

Odpowiednik macOS-owego `CustomWhisper`, ale bez importu plików i bez
wklejania przez Accessibility (iOS tego nie oferuje).

Urządzenie docelowe: iPhone 15 (A16, 6 GB RAM). Dystrybucja: sideload przez
Xcode na płatnym koncie Apple Developer.

## Ograniczenia platformy, które ukształtowały ten design

Trzy fakty ustalone w rozeznaniu, każdy odcina jakąś oczywistą drogę:

1. **Klawiatura nie ma mikrofonu.** App Extension Programming Guide: *"Custom
   keyboards, like all app extensions in iOS, have no access to the device
   microphone, so dictation input is not possible."* Próba nagrywania z
   extension kończy się blokadą systemową (`CMSUtility_IsAllowedToStartRecording
   … doesn't have entitlements to record audio`), nawet z `RequestsOpenAccess`.
   Do tego limit pamięci rozszerzenia to ~48–60 MB, a model waży ~600 MB.

2. **Apple nie umie polskiego offline.** Na stronie Feature Availability polski
   jest w sekcji „Dictation", ale **nie ma go** w „Dictation: On-Device and
   Modeless Dictation". Potwierdza to `SpeechTranscriber.supportedLocale(
   equivalentTo:)`, które dla `pl` zwraca `nil`. Cały stos Apple —
   SpeechAnalyzer (iOS 26) i SFSpeechRecognizer z `requiresOnDeviceRecognition`
   — jest bezużyteczny.

3. **Nie da się wystartować nagrywania z tła.** iOS nie pozwala aktywować
   `AVAudioSession` do nagrywania, gdy apka nie jest na pierwszym planie.
   Dotyczy to również `AudioRecordingIntent` z ActivityKit (`Live Activity
   start failed: Target is not foreground`). Live Activity potrafi *zarządzać*
   trwającą sesją, nie rozpocząć nową.

Wniosek: nagrywa zawsze główna apka, na pierwszym planie, a tekst wędruje dalej
przez schowek.

## Wybór modelu

**Parakeet TDT v3 przez FluidAudio**, CoreML na Apple Neural Engine.

| | Parakeet v3 | Whisper large-v3-turbo |
|---|---|---|
| Polski WER (FLEURS) | 7,31% | 4,74% |
| Rozmiar | ~600 MB | ~1,6 GB |
| RAM | niższy (do zmierzenia) | ~1,6 GB |
| Rekomendowany dla | iPhone 13+ | iPhone 15 **Pro** (8 GB) |

Whisper jest po polsku dokładniejszy, ale celuje w 8 GB RAM. Na bazowym
iPhonie 15 z 6 GB to jazda po krawędzi jetsama. Parakeet daje gorszy WER przy
znacznie mniejszym apetycie — i jest już ograny na macOS, więc znane jest, jak
brzmi na realnym polskim tego użytkownika.

Silnik siedzi za protokołem `Transcribing`, więc podmiana na WhisperKit to
zmiana jednej implementacji, bez ruszania koordynatora i jego testów.

### Streaming

`StreamingAsrManager` z **FluidAudio 0.7.9** (commit `a6a0e2c`, ta sama wersja
co w projekcie macOS) jest implementacją sliding window i działa z dowolnym
wczytanym `AsrModels`, w tym v3. Prawdziwy streaming EOU (160 ms) istnieje
tylko dla angielskiego i nie jest tu potrzebny.

Wersję przypinamy przez `exactVersion: "0.7.9"`, nie `from:`. W nowszych
wydaniach FluidAudio pojawia się osobny `SlidingWindowAsrManager`, a
dokumentacja nie potwierdza jednoznacznie, czy obsługuje Parakeeta v3 —
weryfikacja tego API to osobna decyzja, nie efekt uboczny bumpa zależności.

Konfiguracja `.streaming` daje dwupoziomowy wynik jak Apple Speech API:

- `volatileTranscript` — hipoteza, aktualizowana przy każdym oknie
- `confirmedTranscript` — tekst promowany, gdy pewność ≥ 0,80 i jest ≥ 10 s kontekstu

**Korekta po walidacji (czytane ze źródeł 0.7.9, nie z README):** update'y **nie**
przychodzą co ~1 s. `StreamingAsrConfig.hypothesisChunkSeconds` (1,0 s w
`.streaming`) jest w 0.7.9 **martwym polem** — `hypothesisChunkSamples` nie jest
używane w żadnej ścieżce przetwarzania. `appendSamplesAndProcess` odpala okno
dopiero, gdy uzbiera się `chunkSeconds + rightContextSeconds`, czyli w
`.streaming` **11 + 2 = 13 s audio**. Konsekwencje:

- pierwszy tekst na ekranie po ~13 s mówienia plus czas inferencji,
- dyktowanie krótsze niż ~13 s **nie pokaże na ekranie ani jednego słowa** —
  cały tekst przychodzi dopiero z `finish()`,
- `update.text` to tekst **tylko bieżącego okna** (`interim.text`), nie
  narastający transkrypt, więc koordynator dokleja fragmenty i musi wstawiać
  spację — FluidAudio łączy wewnętrznie przez `components.joined(separator: " ")`,
- kolejne okna „niepotwierdzone" **nadpisują** hipotezę, więc podglądowy tekst
  może gubić całe fragmenty. Źródłem prawdy jest wyłącznie `finish()`, który
  składa wynik z `accumulatedTokens`.

Wniosek dla UX: `chunkSeconds` jest pokrętłem, nie stałą. Faza 0 mierzy trzy
warianty (11 s domyślne, 5 s, 3 s), a **decyzja jest z góry: bierzemy najniższą
wartość, która przechodzi bramki** — drabinka 3 → 5 → 11, pierwszy stopień
mieszczący się w limicie opóźnienia (< 5 s ponad czas rzeczywisty na 60 s
audio), pamięci (< 1500 MB) i jakości (≤ ~1 błąd na 5 słów) wygrywa. Przy 3 s
pierwszy tekst pojawia się po ~5 s mówienia.

Cena krótkiego okna jest w mocy obliczeniowej, nie w pamięci: każde okno
przelicza lewy kontekst + okno + prawy kontekst, więc przy 3 s to 7 s audio na
każde 3 s postępu (~2,3× czasu rzeczywistego) wobec 15 s na 11 s postępu
(~1,4×). Dlatego bramka opóźnienia jest wiążąca — i dlatego faza 0 mierzy
wszystkie trzy stopnie, zamiast przyjmować najniższy na wiarę.

Ekran nie może wyglądać na zawieszony w czasie pierwszego okna — poziom wejścia
i „Słucham…" muszą żyć od pierwszej sekundy.

API:

```swift
actor StreamingAsrManager {
    func start(models: AsrModels, source: AudioSource) async throws
    func streamAudio(_ buffer: AVAudioPCMBuffer)   // konwersja w środku
    var transcriptionUpdates: AsyncStream<StreamingTranscriptionUpdate>
    func finish() async throws -> String
    func cancel() async
}
```

`streamAudio` przyjmuje surowy `AVAudioPCMBuffer` i sam konwertuje do 16 kHz
mono Float32 — ręczna obsługa `AVAudioConverter` z macOS-owego `AudioRecorder`
(linie 99–143) jest zbędna.

## Przepływ użytkownika

```
[WhatsApp]  Back Tap ×2
    ↓
[apka na wierzchu]  nagrywa, tekst rośnie na żywo
    ↓  swipe back        ← to jest jednocześnie STOP
[WhatsApp]  long press → Wklej
```

Trzy kroki. Wyjście z apki finalizuje transkrypcję i wrzuca tekst do schowka,
więc czeka on gotowy, zanim użytkownik zdąży podnieść palec. Jawny przycisk
stop istnieje dla tych, którzy wolą kliknąć.

Streaming nie skraca tej ścieżki — usuwa niepewność. Widać, że model łapie
polski, zanim cokolwiek pójdzie dalej.

## Cykl życia nagrywania: tylko pierwszy plan

Rozważone i odrzucone:

- **Background audio + Live Activity** — pozwala dyktować po opuszczeniu apki,
  kosztem ActivityKit, widget extension, App Group, ryzyka cichego nagrywania
  w tle i dodatkowego uzasadnienia przy review. Rozwiązuje problem, którego w
  tym scenariuszu nie ma.
- **Tylko jawny stop, swipe anuluje** — przypadkowe powiadomienie kasowałoby
  pięć minut mówienia.

Wybrane: **foreground-only, swipe = stop**. Bez `UIBackgroundModes`, bez
ActivityKit. Wariant z Live Activity da się dołożyć później jako warstwa nad
tym samym koordynatorem, bez zmiany jego wnętrza.

## Architektura

### Osobne repo

Wspólna powierzchnia z macOS to ~250 linii i będzie się rozjeżdżać: tam batch
`AsrManager`, tu `StreamingAsrManager`. Naprawdę wspólne zostają tylko
`TranscriptionRecord` i enum stanu. Skopiowanie tych linii jest tańsze niż
sprzęgnięcie dwóch apek o różnym cyklu wydawniczym — macOS ma sztywny workflow
z CHANGELOG-iem i bumpem wersji przy każdej zmianie.

Nowe repo `playground/customWhisperMobile`, projekt generowany XcodeGenem
(`project.yml` źródłem prawdy), tak jak w wersji macOS.

### Moduły

```
CustomWhisperMobile/
  App.swift                     — entry, kontener SwiftData
  Core/
    DictationCoordinator.swift  — @Observable, jedyny właściciel stanu
    DictationState.swift        — enum stanu
  Services/
    MicrophoneTap.swift         — AVAudioSession + AVAudioEngine → bufory
    StreamingTranscriber.swift  — opakowanie StreamingAsrManager
    ModelStore.swift            — pobranie i wczytanie AsrModels, progres
    Clipboard.swift             — protokół + UIPasteboard
    DraftStore.swift            — szkic odzyskiwania
  Models/
    TranscriptionRecord.swift   — SwiftData (kopia z macOS)
  Intents/
    StartDictationIntent.swift  — App Intent + AppShortcutsProvider
  Views/
    DictationView.swift         — tekst na żywo, poziom, stop, status modelu
    HistoryView.swift
```

Bez ekranu Ustawień. Model to zawsze v3 (bo polski), auto-kopiowanie zawsze
włączone, historia zawsze zapisywana — nie ma czego ustawiać. Status pobierania
modelu wchodzi inline w `DictationView`.

### Odpowiedzialności

| Moduł | Robi | Zależy od |
|---|---|---|
| `MicrophoneTap` | sesja audio, tap na wejściu, poziom RMS | AVFoundation |
| `StreamingTranscriber` | karmi ASR buforami, wystawia volatile/confirmed | FluidAudio |
| `ModelStore` | pobranie ~600 MB, progres, stan wczytania | FluidAudio |
| `DraftStore` | zrzut i odczyt niedokończonego tekstu | UserDefaults |
| `Clipboard` | `write(_:)` | UIKit |
| `DictationCoordinator` | skleja powyższe, przejścia stanów, zapis | wszystkie + SwiftData |

`MicrophoneTap` i `StreamingTranscriber` nie wiedzą o sobie nawzajem —
koordynator przepina bufory. Dzięki temu mikrofon testuje się bez modelu, a
model bez mikrofonu.

## Stan

```swift
enum DictationState: Equatable {
    case modelUnavailable(needsDownload: Bool)  // niegotowy do użycia
    case preparingModel(Double)                 // progres 0...1
    case idle                                   // wczytany, gotowy
    case recording
    case finalizing                             // domykanie streamingu
    case error(String)
}

@Observable final class DictationCoordinator {
    private(set) var state: DictationState = .modelUnavailable(needsDownload: true)
    private(set) var confirmedText = ""   // narasta co ~11 s
    private(set) var volatileText  = ""   // podmieniany co ~1 s
    private(set) var elapsed: TimeInterval = 0
    private(set) var level: Float = 0

    var displayText: String { confirmedText + volatileText }
}
```

Rozdzielenie `confirmed` / `volatile` służy UI: volatile renderowany
przygaszony, żeby było widać, że ten fragment może się jeszcze zmienić.

`modelUnavailable(needsDownload:)` rozróżnia dwie sytuacje, które dla
użytkownika wyglądają zupełnie inaczej: `true` to pierwsze uruchomienie i
pobranie ~600 MB, `false` to model leżący na dysku, ale wyładowany z pamięci
(po ostrzeżeniu o pamięci) — wczytanie z dysku trwa sekundy i nie wymaga sieci.
`preparingModel(Double)` obsługuje oba przypadki, różniąc się tylko etykietą
postępu.

## Przepływy

### Start przez Back Tap

```
Back Tap ×2 → Shortcuts → StartDictationIntent (openAppWhenRun = true)
            → apka na wierzch → scenePhase == .active → coordinator.start()
```

**Intent nie startuje nagrywania sam.** `perform()` potrafi wykonać się, zanim
apka jest realnie na pierwszym planie, a mikrofon w tle nie ruszy. Intent
stawia flagę, nagrywanie rusza na `scenePhase → .active`.

`AppShortcutsProvider` rejestruje skrót w Siri i Spotlight automatycznie.

**Korekta po walidacji:** to, że pozycja „Dyktuj" pojawi się **na liście Back
Tapa**, jest założeniem niepotwierdzonym w dokumentacji. Apple opisuje sekcję
Skróty w Back Tapie jako zależną od tego, „co jest dostępne w aplikacji Skróty",
a App Shortcuts z `AppShortcutsProvider` nie trafiają do „Moich skrótów".
**Decyzja:** Back Tap stawia się skrótem zbudowanym w apce Skróty —
jednoczynnościowym, z akcją „Dyktuj" — i ten skrót przypisuje się do
dwukrotnego stuknięcia. `AppShortcutsProvider` zostaje w projekcie, bo daje
„Hej Siri, dyktuj" i wynik w Spotlighcie bez żadnej konfiguracji, ale nie jest
drogą do Back Tapa i plan tak go opisuje.

**Back Tap gdy apka jest już na pierwszym planie** nie generuje przejścia
`scenePhase → .active`. Sama flaga konsumowana przy aktywacji jest wtedy
podwójnie zła: nic nie dzieje się teraz, a przy najbliższym powrocie do apki
rusza nagrywanie, którego nikt nie zamawiał. Intent musi więc działać
natychmiast, gdy apka żyje, a flaga potrzebuje krótkiego terminu ważności.

### Nagrywanie

```
MicrophoneTap ──bufor──→ coordinator ──→ StreamingTranscriber.streamAudio()
              ──poziom─→ coordinator

StreamingTranscriber.updates (AsyncStream) ──→ coordinator
      isConfirmed  → confirmedText += text; volatileText = ""; DraftStore.save()
      !isConfirmed → volatileText = text
```

### Stop

Przycisk i swipe out wykonują ten sam kod. Kolejność jest częścią kontraktu:

```
1. state = .finalizing
2. beginBackgroundTask()        // przeżyć swipe out
3. microphoneTap.stop()
4. clipboard.write(displayText) // ← MIGAWKA, póki jesteśmy na pierwszym planie
5. draftStore.save(displayText)
6. let text = try await transcriber.finish()
7. clipboard.write(text)        // nadpisanie pełnym wynikiem
8. recordStore.save(text)       //   potem trwały zapis
9. draftStore.clear()
10. endBackgroundTask()
11. state = .idle
```

Schowek przed zapisem, bo przy swipe'cie użytkownik już wraca do docelowej
apki. SwiftData może zapisać się po fakcie.

**Korekta po walidacji — dwufazowy zapis do schowka.** Dostęp do
`UIPasteboard` z tła jest przez iOS ograniczany; dla czytania jest to
udokumentowane od iOS 9, a doniesienia o zapisie z `applicationDidEnterBackground`
mówią o zachowaniu niestabilnym. Cała główna ścieżka apki („swipe = stop =
kopiuj") wisi więc na czymś, czego Apple nie gwarantuje. Dlatego schowek
dostaje **migawkę bieżącego tekstu, zanim apka zejdzie z pierwszego planu**
(krok 4), a pełny wynik nadpisuje ją najlepszym staraniem (krok 7). W
najgorszym razie użytkownik wkleja tekst bez ostatniego okna, a nie pusty
schowek. Kolejność ta ratuje też przypadek presji pamięci: najpierw zapisujemy
to, co mamy, dopiero potem uruchamiamy inferencję, która pamięć **zwiększa**.

Bez `beginBackgroundTask` iOS może zawiesić proces w środku `finish()`. Zasób
tła jest wstrzykiwany protokołem, żeby kolejność kroków dała się przetestować
bez UIKit.

Uwaga na fałszywy dowód w tej sprawie: to, że skopiowany na Macu tekst wkleja
się na iPhonie, **nie** świadczy o tym, że apka w tle może pisać do schowka. To
Uniwersalny schowek (Handoff) — zapis robi apka na Macu **na pierwszym planie**,
a iOS tylko odbiera zawartość przez Continuity. Pytanie „czy zbackgroundowana
apka iOS może zapisać do `UIPasteboard`" pozostaje otwarte i rozstrzyga je
pomiar na urządzeniu w fazie 0.

## Obsługa błędów

### Wymogi platformy

**Przerwania sesji audio** (`AVAudioSession.interruptionNotification`) — telefon,
alarm, Siri, FaceTime. Bez obsługi silnik zostaje w stanie zombie i kolejne
nagranie nie ruszy. Zachowanie: **przerwanie = stop**, finalizujemy to, co jest.

**Zmiana route'u** (`routeChangeNotification`) — wpięcie AirPodsów w trakcie.
`AVAudioEngine` wymaga przeładowania; traktujemy identycznie jak przerwanie.

**Zgoda na mikrofon** — `.notDetermined` → systemowy prompt, `.denied` → ekran
z przyciskiem do Ustawień. W przeciwieństwie do macOS **nie trzeba restartować
apki**; `AVAudioSession` łapie świeżą zgodę od ręki. Cała logika z
`relaunchApplication()` i stale TCC z macOS-owego `Permissions.swift` odpada.

**Ostrzeżenie o pamięci** (`didReceiveMemoryWarning`) — realne przy 6 GB:
- nagrywamy → **natychmiast finalizuj**, ratuj tekst przed jetsamem
- bezczynni → wyładuj model, wczytaj ponownie przy następnym dyktowaniu

### Pobieranie modelu

~600 MB jednorazowo: progres, obsługa braku sieci z retry, sprawdzenie wolnego
miejsca przed startem. **Domyślnie tylko Wi-Fi**, z jawnym „pobierz mimo to" na
komórce.

### Szkic odzyskiwania

Przy każdym potwierdzonym chunku (~11 s) `confirmedText` ląduje w
`UserDefaults`. Przy starcie, jeśli szkic istnieje: „Znaleziono niedokończone
dyktowanie, odzyskać?".

Chroni najgorszy przypadek — ubicie apki w połowie dyktowania sześciominutowego
tekstu. Udana finalizacja **musi** wyczyścić szkic, inaczej propozycja
odzyskania wraca przy każdym uruchomieniu.

### Przypadki brzegowe

- **Puste nagranie** (<1 s lub cisza) → `finish()` zwraca pustkę → schowek
  **nie** nadpisany, rekord **nie** zapisany.
- **Swipe w trakcie `.finalizing`** → już w background tasku, dokańczamy.
- **Back Tap gdy `.recording`** → stop, nie nowy start.
- **Back Tap gdy `.modelUnavailable`** → apka na wierzch z ekranem pobierania
  lub wczytywania, zamiast po cichu nic nie robić.

## Testy

### Szwy

```swift
protocol AudioTapping {
    var onBuffer: ((AVAudioPCMBuffer) -> Void)? { get set }
    var onLevel:  ((Float) -> Void)? { get set }
    func start() throws
    func stop()
}

protocol Transcribing {
    func start() async throws
    func stream(_ buffer: AVAudioPCMBuffer)
    var updates: AsyncStream<TranscriptUpdate> { get }
    func finish() async throws -> String
    func cancel() async
}

protocol ClipboardWriting { func write(_ text: String) }
```

`TranscriptUpdate` (`text`, `isConfirmed`) to typ własny, nie
`StreamingTranscriptionUpdate` z FluidAudio — testy koordynatora nie zależą od
biblioteki, a podmiana silnika ich nie rusza.

### Zakres testów jednostkowych

`DictationCoordinator` niesie ciężar:

- start → `.recording`
- update `isConfirmed` → `confirmedText` rośnie, `volatileText` czyszczony
- update `!isConfirmed` → `volatileText` podmieniony, `confirmedText` nietknięty
- stop → schowek zapisany **przed** rekordem (kolejność, nie tylko fakt)
- pusty wynik → schowek nienadpisany, rekord niezapisany
- przerwanie w trakcie → finalizuje jak stop
- ostrzeżenie o pamięci w trakcie → finalizuje
- Back Tap gdy `.recording` → stop, nie restart
- start gdy `.modelUnavailable` → nie nagrywa
- ostrzeżenie o pamięci gdy `.idle` → model wyładowany, stan
  `.modelUnavailable(needsDownload: false)`, kolejny start wczytuje z dysku bez
  pobierania

`DraftStore` — zapis przy potwierdzonym chunku, wyczyszczenie po finalizacji,
wykrycie przy starcie.

`TranscriptionRecord` — formatery, przeniesione z macOS wraz z istniejącym
`TranscriptionRecordTests`.

### Poza testami jednostkowymi

`MicrophoneTap` to głównie konfiguracja `AVAudioSession`; symulator nie ma
wejścia audio, a atrapowanie AVFoundation testowałoby atrapę. Lista kontrolna
na urządzeniu:

- Back Tap z zablokowanego ekranu i z innej apki
- odmowa zgody → ekran z linkiem → nadanie zgody bez restartu
- **połączenie przychodzące w trakcie dyktowania** → tekst ocalał
- pobranie modelu na Wi-Fi, przerwanie sieci w połowie
- dyktowanie 10 min → obserwacja RAM w Instruments

### Metoda

TDD na koordynatorze i `DraftStore` — czysta logika, testy piszą się szybciej
niż implementacja. Adaptery powstają jako cienkie warstwy bez testów
jednostkowych, weryfikowane spikem i listą na urządzeniu.

## Zakres MVP

### Wchodzi

1. Dyktowanie ze streamingiem (Parakeet v3, tekst na żywo, volatile przygaszony)
2. Auto-kopiowanie po stopie (przycisk **albo** swipe out)
3. Back Tap przez App Intent + `AppShortcutsProvider`
4. Historia: lista, podgląd, kopiuj, usuń, szukaj
5. Szkic odzyskiwania
6. Pobieranie modelu: progres, Wi-Fi domyślnie, retry
7. Hartowanie iOS: przerwania, route, pamięć, zgody

### Nie wchodzi

Keyboard extension (etap 2), Live Activity, auto-stop VAD, korekta LLM, wybór
modelu v2/v3, import plików, eksport, diaryzacja.

Odrzucone świadomie:

- **Auto-stop przy ciszy** — przy dyktowaniu staje się wrogiem: zawieszasz się
  na pół sekundy szukając słowa, a nagranie się ucina. Stop jest i tak darmowy.
- **Korekta LLM** — na macOS działa przez LM Studio na localhoście. Na iPhonie
  15 obok Parakeeta nie ma na to pamięci, a wołanie po sieci łamie „w pełni
  lokalnie".
- **Wybór v2/v3** — v2 jest angielski, dyktowanie jest polskie.

## Kolejność realizacji

**Faza 0 — spike pomiarowy.** Goły projekt, wczytanie v3 na iPhonie 15,
przepuszczenie gotowego nagrania przez `StreamingAsrManager`. Dwie liczby: peak
RAM i czy A16 nadąża w czasie rzeczywistym. Bramka decyzyjna: streaming czy
batch.

**Faza 1 — rdzeń, TDD, zero UI.** `DictationCoordinator`, protokoły, atrapy,
`DraftStore`. Cała logika przejść i kolejności zamknięta w testach przed
pierwszym widokiem.

**Faza 2 — adaptery.** `MicrophoneTap`, `StreamingTranscriber`, `ModelStore`,
`Clipboard`.

**Faza 3 — UI.** `DictationView`, `HistoryView`. Po tej fazie dyktowanie
działa.

**Faza 4 — Back Tap.** Intent, `AppShortcutsProvider`, wpięcie w `scenePhase`.

**Faza 5 — hartowanie.** Przerwania, route, pamięć, zgody, lista kontrolna na
urządzeniu.

## Ryzyka

1. **A16 nie wyrobi ze streamingiem.** Znalezione dane o pamięci są sprzeczne
   (66 MB vs 800 MB) i wszystkie dotyczą Maca. Jeśli układ nie nadąża,
   `AsyncStream` puchnie niezauważenie i kończy się jetsamem w połowie
   dyktowania. Rozbraja to faza 0; fallback to batch, reszta architektury bez
   zmian dzięki protokołowi `Transcribing`.

2. **Okno finalizacji przy swipe out.** Założenie, że `beginBackgroundTask`
   wystarczy na domknięcie ostatniego chunku (~5 s bazowo, rozszerzalne do
   ~30 s). Przy streamingu doliczyć trzeba tylko ostatnie <11 s, co na ANE
   powinno zająć ułamek sekundy — ale to niezmierzone.

3. **Timing App Intentu.** Wzorzec „flaga + `scenePhase`" pochodzi z forów
   Apple, nie z dokumentacji. Może wymagać dostrojenia.

4. **Jakość polskiego w Parakeecie v3.** 7,31% WER na FLEURS to czytane zdania
   studyjne, nie mówienie w biegu. Może się okazać, że potrzebny jest
   WhisperKit — dlatego `Transcribing` jest protokołem od pierwszego dnia.

5. **Bufory audio dostarczone poza kolejnością.** Najbardziej podstępne ryzyko
   tej apki, bo *udaje* ryzyko nr 4. `AVAudioEngine.installTap` daje bufor
   ważny tylko na czas wywołania bloku, a odpalanie osobnego `Task` na każdy
   bufor nie gwarantuje kolejności dotarcia do aktora ASR. Efekt: przemieszane
   albo śmieciowe audio, czyli transkrypcja, która brzmi jak „model nie ogarnia
   polskiego" — i prowadzi do fałszywej decyzji o przesiadce na WhisperKit.
   Rozbrojenie: kopia bufora w bloku tapa i **jeden** uporządkowany kanał
   (`AsyncStream` z jednym konsumentem) między mikrofonem a silnikiem.

6. **Zapis do schowka po zejściu z pierwszego planu.** Patrz kontrakt stopu —
   rozbrojone dwufazowym zapisem i zmierzone na urządzeniu w fazie 0.

7. **Pobranie 600 MB przez komórkę.** FluidAudio używa
   `URLSessionConfiguration.default`, w której `allowsCellularAccess` i
   `allowsExpensiveNetworkAccess` są włączone. „Domyślnie tylko Wi-Fi" nie
   zadzieje się samo — wymaga bramki `NWPathMonitor` **przed** wywołaniem
   pobrania. Do tego `DownloadUtils.loadModels` przy pierwszym nieudanym
   wczytaniu **kasuje katalog modelu i pobiera go ponownie**, więc awaria
   wczytania może po cichu kosztować drugie 600 MB.

## Walidacja inwersją — co się zmieniło w tym dokumencie

Data: 2026-07-30. Metoda: pytanie „jak zagwarantować, że ta apka zawiedzie?",
a potem sprawdzenie każdej odpowiedzi w źródłach zamiast w pamięci. Poprawki
wprowadzone wyżej, wraz z podstawą:

| Co spec twierdził | Jak jest | Podstawa |
|---|---|---|
| Hipoteza co ~1 s | Update co `chunkSeconds + rightContext` (13 s w `.streaming`); `hypothesisChunkSeconds` to martwe pole | `StreamingAsrManager.swift:224–360, 507–514` w v0.7.9 |
| `update.text` narasta | To tekst tylko bieżącego okna; łączenie ze spacją po naszej stronie | `StreamingAsrManager.swift:327–360, 382–392` |
| Back Tap pokaże „Dyktuj" sam | Niepotwierdzone; lista zależy od zawartości apki Skróty | Apple Support: Back Tap / Run shortcuts |
| Schowek po swipe'cie zadziała | Dostęp do schowka z tła ograniczany; potrzebna migawka przed zejściem z pierwszego planu | Apple Developer Forums (wątki o `UIPasteboard` w tle) |
| Pobieranie „domyślnie Wi-Fi" | `URLSessionConfiguration.default` pozwala na komórkę; bramka po naszej stronie | `ModelRegistry.swift:88–97`, `DownloadUtils.swift:11` |
| — (brak w specu) | Bufor z tapa trzeba kopiować i podawać w kolejności | Apple Developer Forums o `installTap`; brak gwarancji kolejności `Task` |
| — (brak w specu) | Model w Application Support wchodzi do backupu iCloud (600 MB) → `isExcludedFromBackupKey` | `AsrModels.defaultCacheDirectory` |

Świadome odstępstwa od pierwotnego designu, przyjęte po walidacji: licznik
`elapsed` wypada z MVP (poziom wejścia i status wystarczają jako oznaka życia,
a drugi animowany element konkuruje z tekstem na żywo), a `displayText` jest
odtąd opisany jako podgląd, nie źródło prawdy.

## Źródła

- [App Extension Programming Guide: Custom Keyboard](https://developer.apple.com/library/archive/documentation/General/Conceptual/ExtensibilityPG/CustomKeyboard.html)
- [Recording audio in keyboard extension — Apple Developer Forums](https://developer.apple.com/forums/thread/742601)
- [Unable to trigger AudioRecordingIntent from background — Apple Developer Forums](https://developer.apple.com/forums/thread/815725)
- [iOS & iPadOS Feature Availability — Apple](https://www.apple.com/ios/feature-availability/)
- [Canary-1B-v2 & Parakeet-TDT-0.6B-v3 (arXiv 2509.14128)](https://arxiv.org/pdf/2509.14128)
- [FluidAudio](https://github.com/FluidInference/FluidAudio)
- [iOS Speech Recognition in 2026 — Forasoft](https://www.forasoft.com/blog/article/speech-recognition-with-neural-networks-on-ios-1621)
- [Adapting to iOS 26.4 — Wispr Flow](https://docs.wisprflow.ai/articles/6269634092-adapting-to-ios-26-4)
- [WhisperBoard — architektura klawiatury z WhisperKit](https://github.com/fmachta/WhisperBoard)
- [FluidAudio v0.7.9 — `StreamingAsrManager.swift`](https://github.com/FluidInference/FluidAudio/blob/v0.7.9/Sources/FluidAudio/ASR/Streaming/StreamingAsrManager.swift)
- [FluidAudio v0.7.9 — `AsrModels.swift`](https://github.com/FluidInference/FluidAudio/blob/v0.7.9/Sources/FluidAudio/ASR/AsrModels.swift)
- [Apple Support: Tap the back of iPhone to perform actions or shortcuts](https://support.apple.com/guide/iphone/back-tap-iphaa57e7885/ios)
- [Apple Support: Run shortcuts by tapping the back of your iPhone](https://support.apple.com/guide/shortcuts/run-shortcuts-tapping-iphone-apd897693606/ios)
- [Apple Developer Forums: Writing tapped buffers to disk asynchronously](https://developer.apple.com/forums/thread/724354)
- [Apple Developer Forums: UIPasteboard w tle / w rozszerzeniach](https://developer.apple.com/forums/thread/13760)
- [`beginBackgroundTask(expirationHandler:)`](https://developer.apple.com/documentation/uikit/uiapplication/beginbackgroundtask(expirationhandler:))
