# CustomWhisper Mobile

Lokalne dyktowanie po polsku na iPhonie. Stuknij dwa razy w plecki, mów,
wróć do swojej apki i wklej.

Nic nie opuszcza telefonu — poza jednorazowym pobraniem modelu.

> **Status: kod kompletny, faza 0 zmierzona na iPhonie 15.** Cała logika ma
> testy jednostkowe (50, zielone). Model mieści się w 29 MB RAM, transkrypcja
> polskiego wychodzi bardzo dobrze, `finish()` trwa 0,09 s. Zostaje lista
> kontrolna fazy 5.
> Szczegóły w sekcji [Co zmierzone, co zostało](#co-zmierzone-co-zostało).

## Jak działa

Back Tap uruchamia App Intent, który wynosi apkę na pierwszy plan i startuje
nagrywanie. NVIDIA Parakeet TDT v3 (CoreML, Apple Neural Engine, przez
[FluidAudio](https://github.com/FluidInference/FluidAudio)) transkrybuje
strumieniowo. Wyjście z apki finalizuje transkrypcję i wrzuca ją do schowka.

Tekst na ekranie pojawia się **oknami**, nie słowo po słowie: FluidAudio
przetwarza fragmenty o stałej długości, więc pierwszy fragment widać dopiero po
**kilkunastu sekundach** mówienia (okno 11 s + 2 s prawego kontekstu). Wskaźnik
poziomu działa od pierwszej sekundy — po nim widać, że apka słucha.

Okno 11 s to wynik pomiaru na iPhonie 15, nie domyślna wartość. Krótsze okna
pokazują tekst szybciej (przy 3 s już po ~2 s mówienia), ale **psują tekst
końcowy** — na granicach okien duplikują się sylaby (`użytkownikami.ikami`,
`przekażą.żemy`). Ponieważ to właśnie tekst z `finish()` ląduje w schowku,
wybrano jakość zamiast responsywności.
Szczegóły w [pomiarze fazy 0](docs/superpowers/measurements/faza-0-spike.md).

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
export XCODE_DEVELOPMENT_TEAM=XXXXXXXXXX   # Twój Team ID, najlepiej w ~/.zshrc
xcodegen generate
open CustomWhisperMobile.xcodeproj
```

Podepnij iPhone'a, ⌘R.

Zespół podpisujący wchodzi do projektu ze zmiennej środowiskowej, a nie z
interfejsu Xcode — wybór klikniętego w Xcode zespołu kasowałoby każde kolejne
`xcodegen generate`. Team ID znajdziesz w
[developer.apple.com/account](https://developer.apple.com/account) →
Membership. Bez tej zmiennej projekt się wygeneruje, ale Xcode poprosi o
wybranie zespołu przy pierwszym buildzie.

Darmowe konto Apple Developer wystarczy; buildy z takiego zespołu wygasają po
7 dniach i wymagają ponownej instalacji.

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

## Co zmierzone, co zostało

Faza 0 na iPhonie 15 zamknęła największe ryzyka projektu:

- **Polski w Parakeecie v3 jest bardzo dobry** — nazwy własne, fleksja i
  interpunkcja wychodzą sensownie na zwykłej rozmowie (nie czytaniu studyjnym).
  Ryzyko „trzeba będzie przesiąść się na WhisperKit" jest zamknięte.
- **Pamięć to nie problem** — 29 MB peak wobec limitu 1500 MB. A16 z 6 GB nie
  jest tu wąskim gardłem, wbrew obawom ze specu.
- **Okno finalizacji po swipe'cie jest darmowe** — `finish()` trwa 0,09 s przy
  budżecie 25 s, więc ryzyko „nie zdążymy domknąć po swipe oucie" znika.
- **Model waży 483 MB**, nie ~600 MB jak zakładał spec.
- **Zapis do schowka z tła NIE działa** (iOS 26.5.2) — system odrzuca go przez
  `PBErrorDomain Code=11`, i to mimo ważnego zasobu tła. Dlatego migawka leci
  przy `scenePhase == .inactive`, w ostatniej chwili, w której iOS na to
  pozwala. Skutek: po swipe oucie w schowku jest tekst **z momentu wyjścia**,
  a nie pełny wynik finalizacji; pełny jest po powrocie pod „Kopiuj tekst"
  i w historii.

Została jedna niewiadoma: czy „Dyktuj" pojawia się na liście Back Tapa bez
ręcznego budowania skrótu w apce Skróty (faza 5, punkt 1a).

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
- [Pomiar fazy 0](docs/superpowers/measurements/faza-0-spike.md)
- [Lista kontrolna fazy 5](docs/superpowers/measurements/faza-5-lista-kontrolna.md)

## Licencja

[MIT](LICENSE). Model Parakeet TDT v3 i FluidAudio mają własne licencje.
