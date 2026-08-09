# Faza 0 — pomiar streamingu Parakeet v3

Data: 2026-07-30
FluidAudio 0.7.9, Parakeet TDT v3
**Urządzenie: iPhone 15 (A16), iOS 26.5.2** — pomiar wiążący.
Kolumny „symulator" (M3 Max, bez ANE) zostawione dla porównania, bo różnica
między nimi jest sama w sobie wnioskiem.

Próbka: `drawstreak-chat-01-07-2026_first-minute.ogg` → 16 kHz mono WAV.
60,0 s naturalnej rozmowy po polsku (nie czytanie studyjne), ~8 s naturalnych
pauz, poziom średni −19,2 dB. **Pierwsze 3,17 s to cisza** — o tyle skorygowana
jest kolumna „pierwszy update".

| Metryka | iPhone 15 | symulator M3 Max |
|---|---|---|
| RAM po wczytaniu modelu | 28 MB | 21 MB |
| Czas wczytania modelu (z pobraniem) | 189,2 s | 282,6 s |
| **Rozmiar modelu na dysku** | **483 254 213 bajtów** | to samo |
| Zapis do schowka z tła | **NIE DZIAŁA** (patrz niżej) | niesprawdzone |

## Wyniki na urządzeniu

| chunkSeconds | pierwszy update (−cisza) | update'y (potw.) | ponad czas rzecz. | finish() | peak RAM |
|---|---|---|---|---|---|
| **11** | 13,8 s → **10,6 s** | 6 (6) | 4,0 s | **0,09 s** | 29 MB |
| 5 | 7,5 s → **4,3 s** | 13 (12) | 4,0 s | 0,14 s | 24 MB |
| 3 | 5,3 s → **2,1 s** | 21 (17) | 3,9 s | 0,14 s | 25 MB |

## Najważniejszy wniosek: bramka opóźnienia nie działa tak, jak zakładał plan

Na symulatorze opóźnienie rosło przy krótszym oknie (4,5 → 5,9 → 8,2 s) i
wyrzucało konfiguracje 3 s i 5 s. **Na urządzeniu wszystkie trzy dają ~4,0 s.**

To nie przypadek — to znak, że mierzona wartość **nie jest kosztem inferencji**,
tylko narzutem samego harnessu: pętla karmiąca robi 600 iteracji
`Task.sleep(100 ms)`, a każda kosztuje ~6,7 ms ponad nominał. Na ANE inferencja
jest praktycznie darmowa względem czasu rzeczywistego; potwierdza to `finish()`,
które spadło z 1,49 s (symulator) na **0,09 s** (urządzenie) — 16×.

Konsekwencja: **bramka „< 5 s ponad czas rzeczywisty" nie odrzuca na A16 żadnej
konfiguracji**, a więc nie jest kryterium wyboru. Reguła z planu („bierz
najniższą wartość, która przechodzi bramki") wskazywałaby wtedy na 3 s. Decyzję
podjęto inaczej — patrz niżej.

## Jakość polskiego

**Bardzo dobra i w pełni zdatna do użytku** przy każdej konfiguracji. Fleksja,
interpunkcja i nazwy własne wychodzą sensownie na zwykłej rozmowie. Bramka
„≤ ~1 błąd na 5 słów" (czyli ~24 błędy na tej próbce) przechodzi z ogromnym
zapasem — najgorsza konfiguracja ma ich ~7. **Ryzyko nr 4 ze specu (przesiadka
na WhisperKit) — zamknięte.**

Ale jakość **monotonicznie spada wraz ze skracaniem okna**, i to w tekście
z `finish()`, nie tylko w podglądzie — czyli w tym, co ląduje w schowku.
Mechanizm: krótsze okno = więcej granic = więcej miejsc, gdzie nakładający się
kontekst zostaje wypisany dwa razy.

| chunk | usterki na 60 s | przykłady |
|---|---|---|
| 11 | ~2 | `DrawSTR`, dziwna kropka w `I tak.` |
| 5 | ~4 | `jesteś.śmy`, `Znacznik` (halucynacja), `pod znakiem, które startu`, `na przez` |
| 3 | ~7 | `przekażą.żemy`, `dzisiaj.isiejszy`, `nieego się nie`, `użytkownikami.ikami`, `Drawstrick` |

Zjawisko **nie zależy od sprzętu** — identyczne na symulatorze i na urządzeniu.

## Sklejanie fragmentów vs finish()

Praktycznie identyczne przy każdej konfiguracji — różnią się wyłącznie spacjami
na złączeniach (nasze `joined` wstawia spację tam, gdzie `finish()` skleja bez
niej). **Podgląd nie gubił całych fragmentów**, wbrew obawie ze specu. Źródłem
prawdy zostaje `finish()`, ale `displayText` okazuje się wierniejszy, niż
zakładano.

## WYBRANE chunkSeconds: 11
## WERDYKT: STREAMING

Wszystkie bramki przechodzą z zapasem: peak RAM 29 MB wobec limitu 1500 MB
(50×), `finish()` 0,09 s wobec 25 s (270×), opóźnienie 4,0 s wobec 5 s.

**Wybór 11 s jest świadomym odstąpieniem od reguły „najniższa, która przechodzi
bramki".** Reguła zakładała, że bramka opóźnienia będzie wiążąca i rozstrzygnie
wybór; na A16 nie rozstrzyga niczego. Gdy jedynym realnym kryterium zostaje
jakość, wygrywa najdłuższe okno. Kompromis przyjęty świadomie:

- **Zysk:** najczystszy tekst w schowku (~2 usterki wobec ~7 przy 3 s).
  Zdublowane sylaby typu `użytkownikami.ikami` wymagają ręcznej poprawki po
  wklejeniu, więc psują dokładnie to, po co ta apka istnieje.
- **Koszt:** pierwszy tekst dopiero po ~10,6 s mówienia, a dyktowanie krótsze
  niż ~13 s **nie pokaże na ekranie ani słowa** aż do stopu. Rozbraja to
  wskaźnik poziomu (żywy od pierwszej sekundy) i jawna zapowiedź w
  `DictationView` mówiąca o „kilkunastu sekundach".

Decyzja zatwierdzona przez użytkownika po przedstawieniu obu wyjść.

**Gdyby kiedyś trzeba było skrócić czas do pierwszego tekstu**, nie tykaj
`chunkSeconds` — to kupuje responsywność za jakość finalnego tekstu. Tnij
`rightContextSeconds` (dziś 2 s), który opóźnia każde okno, nie psując
sklejania.

## Konsekwencje dla kodu

1. `AppConstants.expectedModelBytes` = **483_254_213** (spec mówił „około
   600 MB"; zawyżona stała dawałaby pasek stojący na ~80%)
2. `AppConstants.streamingChunkSeconds` = **11.0**
3. Zapowiedź w `DictationView`: „po **kilkunastu** sekundach mówienia"

## Test schowka w tle: ZAPIS Z TŁA NIE DZIAŁA

> **Sprostowanie.** Pierwotnie zapisano tu wynik `Z-TLA-OK` i wniosek, że zapis
> z tła działa. **Wniosek był błędny, a test wadliwy.** Spike odczytywał schowek
> z tego samego procesu, który go zapisał, a `UIPasteboard` zwraca wtedy
> lokalną kopię również wtedy, gdy zapis do serwera schowka został odrzucony.
> Test wyglądał na zielony, nie sprawdzając tego, co miał sprawdzać.

Rozstrzygnął dopiero pomiar na działającej apce: dyktowanie, swipe out, próba
wklejenia **w innej aplikacji** (Notatki). Log z urządzenia:

```
[DICTATION] scenePhase: background
[DICTATION] prolog: start
[DICTATION] zasob tla: przyznany
[DICTATION] prolog: migawka 528 znakow, zasob tla wziety
[DICTATION] stop: finish() zwrocil 551 znakow
[DICTATION] stop: zapisuje do schowka 551 znakow
Could not save pasteboard named com.apple.UIKit.pboard.general.
Error Domain=PBErrorDomain Code=11
```

Cała ścieżka wykonuje się poprawnie — zasób tła przyznany, `finish()` zwraca
tekst, kod woła zapis — a system i tak go odrzuca. **Posiadanie zasobu tła nie
uprawnia do pisania do schowka.** To dwa różne mechanizmy: `beginBackgroundTask`
kupuje czas procesora, nie prawa do schowka.

### Wniosek projektowy

`scenePhase == .background` to **za późno** na jakikolwiek zapis do schowka.
Ostatnim momentem jest `.inactive`. Stąd `DictationCoordinator.snapshotToClipboard()`
wołane przy `.inactive`: kopiuje bieżący tekst i **nie** przerywa nagrywania.

Konsekwencje, przyjęte świadomie:

- Po swipe oucie w schowku ląduje tekst **z chwili wyjścia z apki**, a nie pełny
  wynik `finish()`. Przy oknie 11 s może brakować ostatnich kilkunastu sekund
  mówienia.
- `.inactive` przychodzi też przy Centrum sterowania i banerze powiadomienia,
  więc schowek bywa nadpisywany bez wychodzenia z apki.
- Pełny tekst jest zawsze dostępny po powrocie — przyciskiem „Kopiuj tekst"
  i w historii.

## Czego ten pomiar NIE rozstrzygnął

- Peak RAM przy dyktowaniu 10-minutowym (tu mierzono 60 s) — punkt 21 listy
  kontrolnej fazy 5.
- Czy „Dyktuj" pojawia się na liście Back Tapa bez ręcznie zbudowanego skrótu —
  punkt 1a listy kontrolnej fazy 5.
