# CustomWhisper Mobile

Lokalne dyktowanie po polsku na iPhonie. Stuknij dwa razy w plecki, mów,
wróć do swojej apki i wklej.

Nic nie opuszcza telefonu — poza jednorazowym pobraniem modelu.

> **Status: kod kompletny, niezweryfikowany na urządzeniu.** Cała logika ma
> testy jednostkowe (50, zielone na symulatorze), ale faza 0 (pomiar
> streamingu) i faza 5 (lista kontrolna na iPhonie) czekają na sprzęt.
> Szczegóły w sekcji [Czego jeszcze nie wiemy](#czego-jeszcze-nie-wiemy).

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
| Urządzenie | Apple Silicon (celowane: iPhone 15) |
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

Obecnie wpisany jest darmowy zespół osobisty (`AN86S7QN5M`). Buildy z takiego
konta wygasają po 7 dniach i wymagają ponownej instalacji.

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

## Czego jeszcze nie wiemy

Dwie rzeczy są w kodzie założeniami, nie pomiarami — obie do rozstrzygnięcia
przy pierwszym uruchomieniu na iPhonie:

| Co | Gdzie siedzi | Jak rozstrzygnąć |
|---|---|---|
| Czy A16 wyrabia ze streamingiem (peak RAM, opóźnienie) | `AppConstants.streamingChunkSeconds = 3.0` | faza 0, drabinka 3 → 5 → 11 |
| Rozmiar modelu na dysku (używany do paska postępu) | `AppConstants.expectedModelBytes = 600_000_000` | faza 0 |
| Czy zbackgroundowana apka może pisać do `UIPasteboard` | dwufazowy zapis w `DictationCoordinator.stop()` | faza 0, test schowka |
| Czy „Dyktuj" pojawia się na liście Back Tapa bez budowania skrótu | — | faza 5, punkt 1a |

Kod jest napisany tak, żeby **każda** odpowiedź była bezpieczna: migawka do
schowka leci przed inferencją niezależnie od wyniku testu schowka, a zmiana
okna streamingu to podmiana jednej stałej.

## Testy

```bash
xcodebuild -project CustomWhisperMobile.xcodeproj -scheme CustomWhisperMobile \
  -destination 'platform=iOS Simulator,name=iPhone 17' test
```

Logika koordynatora jest testowana jednostkowo za atrapami — w tym rzeczy,
które łatwo zepsuć niewidocznie: kolejność buforów audio, kolejność „schowek
przed historią" i obecność zasobu tła wokół finalizacji. Adaptery sprzętowe
weryfikuje lista kontrolna w `docs/superpowers/measurements/`.

## Dokumentacja

- [Spec designu](docs/superpowers/specs/2026-07-30-ios-dictation-design.md)
- [Plan implementacji](docs/superpowers/plans/2026-07-30-ios-dictation.md)
- [Lista kontrolna fazy 5](docs/superpowers/measurements/faza-5-lista-kontrolna.md)
