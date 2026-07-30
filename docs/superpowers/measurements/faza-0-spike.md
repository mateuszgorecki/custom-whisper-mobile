# Faza 0 — pomiar streamingu Parakeet v3

Data: 2026-07-30
FluidAudio 0.7.9, Parakeet TDT v3

> ## ⚠️ To pomiar z SYMULATORA, nie z iPhone'a 15
>
> iPhone 15 nie był dostępny (`devicectl`: `unavailable`, transport `None`),
> więc pomiar wykonano na symulatorze iOS 26.4.1 na MacBooku z **M3 Max**.
>
> **Co z tego jest wiążące:** jakość polskiego i rozmiar modelu na dysku —
> zależą od wag modelu i konfiguracji okien, nie od układu.
>
> **Co wymaga powtórzenia na urządzeniu:** peak RAM i opóźnienie. Symulator nie
> ma ANE (FluidAudio pinuje komponenty na `.cpuAndNeuralEngine`), więc liczył
> CPU/GPU M3 Maxa. A16 z ANE może wypaść **lepiej**, nie tylko gorzej —
> kierunek nie jest oczywisty.

Próbka: `drawstreak-chat-01-07-2026_first-minute.ogg` → 16 kHz mono WAV.
60,0 s naturalnej rozmowy po polsku (nie czytanie studyjne), ~8 s naturalnych
pauz, poziom średni −19,2 dB. **Pierwsze 3,17 s to cisza** — o tyle zawyżone
jest „pierwszy update" w tabeli poniżej.

| Metryka | Wartość |
|---|---|
| RAM po wczytaniu modelu | 21 MB (symulator; CoreML mmapuje wagi — na urządzeniu inaczej) |
| Czas wczytania modelu | 282,6 s (w tym pobranie ~483 MB) |
| **Rozmiar modelu na dysku** | **483 254 213 bajtów** |
| Zapis do schowka z tła | **niesprawdzone** — wymaga urządzenia i ręcznego swipe'a |

| chunkSeconds | pierwszy update | update'y (potw.) | ponad czas rzecz. | finish() | peak RAM |
|---|---|---|---|---|---|
| 11 | 15,1 s (−3,2 s ciszy → **11,9 s**) | 6 (6) | **4,5 s** | 1,49 s | 78 MB |
| 5 | 8,7 s (→ **5,5 s**) | 13 (12) | 5,9 s | 2,93 s | 79 MB |
| 3 | 7,2 s (→ **4,0 s**) | 21 (17) | 8,2 s | 4,84 s | 80 MB |

## Jakość polskiego

Ogólnie: **bardzo dobra i w pełni zdatna do użytku.** Nazwy własne łapie
(„DrawStreak" → „Drawstreak"/„Drawstrick"), interpunkcja sensowna, fleksja
poprawna. Bramka „≤ ~1 błąd na 5 słów" przechodzi z dużym zapasem przy każdej
konfiguracji. **Ryzyko nr 4 ze specu (przesiadka na WhisperKit) — zamknięte.**

Ale jakość **wyraźnie spada wraz ze skracaniem okna**, i to w sposób, którego
plan nie przewidział: na granicach okien **duplikują się sylaby**.

**11 s — czysto:**
> …Mateuszowi oczywiście wszystko przekażemy. Z nagrania. …ale w sumie tak na
> dobrą sprawę to nic strasznego się nie dzieje.

**5 s — pojedyncze rozjazdy:**
> …że jesteś**.śmy**. …po prostu **na przez** Instagrama.

**3 s — regularne uszkodzenia na granicach okien:**
> …wszystko przekażą**.żemy** z nagrania… że dzisiaj**.isiejszy** call…
> to nic strasznego się nie **ego się nie** dzieje… z tymi użytkownikami**.ikami**…

To nie jest szum pomiarowy, tylko systematyczny artefakt sklejania: krótsze
okno = więcej granic = więcej miejsc, w których nakładający się kontekst
zostaje wypisany dwa razy. Zjawisko **nie zależy od sprzętu** — wynika z
konfiguracji okien i sposobu, w jaki FluidAudio składa `accumulatedTokens`.

## Sklejanie fragmentów vs finish()

Praktycznie identyczne przy każdej konfiguracji — różnią się wyłącznie
spacjami na złączeniach (nasze `joined` wstawia spację tam, gdzie `finish()`
skleja bez niej). **Podgląd nie gubił całych fragmentów**, wbrew obawie ze
specu. Źródłem prawdy zostaje `finish()`, ale `displayText` okazuje się
wierniejszy, niż zakładano.

Liczba potwierdzeń rośnie przy krótszych oknach (6 → 12 → 17), bo
`minContextForConfirmation` zjeżdża razem z oknem.

## Drabinka 3 → 5 → 11

Plan każe brać **najniższą wartość, która przechodzi bramki**. Bramka
opóźnienia to < 5 s ponad czas rzeczywisty na 60 s audio:

- **3 s → 8,2 s. ODPADA** (i najgorsza jakość)
- **5 s → 5,9 s. ODPADA**
- **11 s → 4,5 s. PRZECHODZI** — RAM 78 MB ≪ 1500 MB, jakość najlepsza,
  `finish()` 1,49 s ≪ 25 s

## WYBRANE chunkSeconds: 11
## WERDYKT: STREAMING

Warunkowo — patrz ramka na górze. Bramki RAM (78 MB wobec limitu 1500 MB) i
`finish()` (1,49 s wobec 25 s) mają tak duży zapas, że nawet kilkukrotnie
gorszy wynik na A16 ich nie ruszy. Napięta jest wyłącznie bramka opóźnienia
(4,5 s wobec 5 s) i tę trzeba potwierdzić na urządzeniu.

**Gdyby na A16 okno 11 s oblało bramkę opóźnienia**, kolejność ratunku nie jest
oczywista: skracanie okna *pogarsza* opóźnienie (patrz tabela), więc trzeba
sięgnąć po `rightContextSeconds` albo `leftContextSeconds`, nie po
`chunkSeconds`. To odwrotnie, niż zakładał plan.

## Konsekwencje dla kodu

1. `AppConstants.expectedModelBytes` → **483_254_213** (było 600_000_000)
2. `AppConstants.streamingChunkSeconds` → **11.0** (było 3.0)
3. Pierwszy tekst po ~13 s mówienia (11 s okna + 2 s prawego kontekstu), więc
   zapowiedź w `DictationView` musi mówić o **kilkunastu**, nie „kilku"
   sekundach — plan przewidział ten warunek wprost.

## Czego ten pomiar NIE rozstrzygnął

- Peak RAM i opóźnienie na A16 (ANE) — wymaga iPhone'a 15.
- Zapis do `UIPasteboard` z tła — wymaga urządzenia i ręcznego swipe'a.
  Dwufazowy zapis w `DictationCoordinator.stop()` zostaje niezależnie od wyniku.
