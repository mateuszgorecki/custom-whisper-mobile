# CustomWhisper Mobile — plan implementacji

## Global Constraints

- **Teksty UI po polsku.**
- **`displayText` to podgląd, nie źródło prawdy.** Źródłem prawdy jest wynik `finish()`.
- Wiadomości commitów po polsku, tryb rozkazujący.

## Walidacja inwersją — rejestr znalezisk

Plan przeszedł inwersję Mungera: „jak zagwarantować, że ta apka zawiedzie?".
Każda odpowiedź została sprawdzona w źródłach (kod FluidAudio 0.7.9,
dokumentacja Apple), nie w pamięci.

| # | Jak zagwarantować porażkę |
|---|---|
| 1 | Uwierzyć, że tekst pojawia się co ~1 s. W 0.7.9 pierwsze okno wymaga 13 s audio, a `hypothesisChunkSeconds` jest martwym polem — dyktowanie 10-sekundowe pokazuje pusty ekran i wygląda na zepsute |
| 2 | Podawać bufory audio osobnymi `Task`ami i nie kopiować bufora z tapa → przemieszane audio udające złą jakość modelu |
| 3 | Finalizować po swipe'cie bez zasobu tła → proces zawieszony w środku `finish()` |
| 4 | Liczyć na zapis do schowka z tła → użytkownik wkleja stare śmieci |
| 5 | Zostawić `.error` bez wyjścia → jedna przelotna awaria blokuje apkę do restartu |
| 6 | Nigdy nie wchodzić w `.preparingModel` → 600 MB leci bez paska postępu, a każde stuknięcie startuje kolejne pobranie |
| 7 | Pobierać model przez komórkę i bez sprawdzenia miejsca na dysku |
| 8 | Zostawić 600 MB modelu w backupie iCloud |
| 9 | Oprzeć jedyne wejście do apki na niesprawdzonym założeniu o liście Back Tapa |
| 10 | Zignorować Back Tap przy apce już na pierwszym planie → nic teraz, niespodziewane nagranie potem |
| 11 | Na presję pamięci najpierw odpalić inferencję (czyli zużyć **więcej** pamięci), potem ratować tekst |
| 12 | Reagować na `.newDeviceAvailable` → sesja ubija świeżo zaczęte nagranie |
| 13 | Kleić fragmenty bez spacji i traktować podgląd jak wynik |
| 14 | Wygenerować projekt bez schematu i bez zespołu podpisu → `xcodebuild test` nie odpala testów, a każde `xcodegen generate` psuje podpisywanie |

## Uwagi o brzegach planu

**Pobieranie tylko po Wi-Fi** jest realizowane bramką `NWPathMonitor` przed
wywołaniem pobrania, a nie konfiguracją `URLSession` — tej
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
