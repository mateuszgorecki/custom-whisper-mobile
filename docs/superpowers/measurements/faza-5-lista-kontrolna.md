# Faza 5 — lista kontrolna na urządzeniu

Data: — · iPhone 15, iOS 26.5.2

**Status: NIEWYKONANA**, poza punktami 10 i 10a, które rozstrzygnął pomiar
schowka (patrz [faza 0](faza-0-spike.md)). Wymaga podłączonego iPhone'a 15.
Wypełnij podczas przechodzenia — kolumna „Wynik" to `tak` / `nie` + notatka.

Punkty oznaczone **[oczek. nie]** sprawdzają, czy negatywne założenie jest
prawdziwe. Wynik `nie` je potwierdza i niczego nie psuje.

## Back Tap i uruchamianie

| # | Scenariusz | Wynik |
|---|---|---|
| 1 | Back Tap (skrót „Dyktuj" z apki Skróty) uruchamia nagrywanie z innej apki | |
| 1a | **[oczek. nie]** „Dyktuj" jest na liście Back Tapa **bez** budowania skrótu w apce Skróty | |
| 1b | „Hej Siri, dyktuj w CustomWhisperMobile" uruchamia nagrywanie | |
| 2 | Back Tap przy zablokowanym ekranie (spodziewaj się żądania odblokowania) | |
| 3 | Back Tap w trakcie nagrywania zatrzymuje | |
| 4 | Back Tap gdy apka jest już na wierzchu startuje **od razu** | |
| 5 | Back Tap przed pobraniem modelu pokazuje bramkę i **nie** nagrywa po pobraniu | |

Punkt 1a to formalność domykająca README: lista Back Tapa pokazuje skróty
z biblioteki apki Skróty, a App Shortcut z `AppShortcutsProvider` do niej nie
trafia — mieszka pod kafelkiem apki, w Spotlight i w Siri. Jeśli mimo to
wyskoczy na liście, z README znika krok „zapisz skrót jako `Dyktuj`".

## Tekst na żywo

| # | Scenariusz | Wynik |
|---|---|---|
| 6 | Pierwszy tekst pojawia się po **~11 s** mówienia (zmierzone 10,6 s: okno 11 s + 2 s prawego kontekstu) | |
| 6a | Dyktowanie krótsze niż ~13 s **nie pokazuje ani słowa** aż do stopu, ale tekst po stopie jest kompletny | |
| 7 | Wskaźnik poziomu reaguje na głos od pierwszej sekundy | |
| 8 | Tymczasowy fragment jest przygaszony, potwierdzony pełną mocą | |

## Schowek

| # | Scenariusz | Wynik |
|---|---|---|
| 9 | Stop przyciskiem kopiuje do schowka | |
| 10 | **[oczek. nie]** Swipe out kopiuje **pełny** tekst | **nie** — `PBErrorDomain Code=11`, w schowku jest migawka z chwili wyjścia (faza 0) |
| 10a | Po swipe oucie w schowku jest migawka z chwili wyjścia, nie pusty schowek | **tak** — 528 znaków z 551 (faza 0) |
| 10b | Po powrocie do apki „Kopiuj tekst" daje pełny wynik `finish()` | |
| 10c | Centrum sterowania / baner powiadomienia w trakcie dyktowania nadpisuje schowek migawką **bez** wychodzenia z apki | |
| 11 | Wklejenie w WhatsApp działa | |
| 24 | Puste nagranie nie nadpisuje schowka | |

Punkt 10c to znana konsekwencja migawki na `.inactive`
(`App.swift:76`) — `.inactive` przychodzi także przy Centrum sterowania
i banerze. Sprawdzenie ma ustalić, czy to uciążliwe w praktyce, nie czy działa.

## Zgody i przerwania

| # | Scenariusz | Wynik |
|---|---|---|
| 12 | Odmowa zgody → ekran z linkiem do Ustawień | |
| 13 | Nadanie zgody bez restartu apki | |
| 14 | Połączenie przychodzące w trakcie → tekst ocalał, kolejne nagranie startuje | |
| 15 | Wyjęcie słuchawek w trakcie → tekst ocalał | |
| 16 | Wpięcie AirPodsów w trakcie → czy nagrywanie działa dalej? | |

## Model: pobieranie i magazyn

| # | Scenariusz | Wynik |
|---|---|---|
| 17 | Pobranie modelu na Wi-Fi z **rosnącym** paskiem postępu | |
| 18 | Próba pobrania na komórce → wstrzymane, z „Pobierz mimo to" | |
| 19 | Przerwanie sieci w połowie pobierania → czytelny błąd, ponowienie wznawia | |
| 20 | Po błędzie apka **nie** jest zablokowana — „Pobierz/Wczytaj model" wraca do gry | |
| 25 | Drugie stuknięcie „Pobierz model" nie startuje drugiego pobierania | |
| 26 | Wyjście z apki w trakcie pobierania → po powrocie pasek nie stoi i nie zaczyna od zera | |
| 27 | Katalog modelu wykluczony z backupu iCloud (`ModelStore.swift:220`) — sprawdź w Ustawienia → iCloud → Zarządzaj magazynem | |

## Reszta

| # | Scenariusz | Wynik |
|---|---|---|
| 21 | Dyktowanie 10 min → peak RAM w Instruments: ___ MB (faza 0 dała 29 MB na 60 s) | |
| 22 | Historia: szukanie, kopiowanie, usuwanie | |
| 23 | Odzyskiwanie szkicu po ubiciu apki z Podglądu apek | |

Scenariusz 23 wywołaj tak: zacznij dyktować, poczekaj aż pojawi się potwierdzony
tekst (patrz punkt 6), ubij apkę przez Podgląd apek, uruchom ponownie.

Scenariusz 18 wywołaj tak: usuń model (odinstaluj i zainstaluj apkę), wyłącz
Wi-Fi, zostaw transmisję komórkową, stuknij „Pobierz model".

Scenariusz 21 wymaga cierpliwości: 10 min ciągłego mówienia, Instruments →
Allocations, odczyt „Persistent Bytes" na końcu. Limit z planu to 1500 MB.

## Znalezione problemy

1. **Zapis do schowka z tła odrzucany przez iOS** (`PBErrorDomain Code=11`),
   mimo ważnego zasobu tła. Naprawione obejściem: migawka przy `.inactive`
   (`fe1743e`). Skutek uboczny do oceny w punkcie 10c.
2. **Pasek postępu stał na 4%** przez całe pobieranie encodera — zawyżona stała
   `expectedModelBytes`. Naprawione (`6a43a76`), do potwierdzenia w punkcie 17.

## Decyzje wynikające z listy

- Punkt 1a na „nie" → README zostaje bez zmian, krok ze skrótem jest konieczny.
  Na „tak" → usuń krok 1 z sekcji „Konfiguracja Back Tapa".
- Punkt 10 na „nie, w schowku jest tylko migawka" → **potwierdzone w fazie 0**;
  migawka jest jedyną ochroną i tak ma zostać.
- Punkt 10c na „tak, i wkurza" → rozważ ograniczenie migawki do wyjścia z apki
  (`willResignActive` bez `.background` w perspektywie) albo pogódź się z tym;
  taniej niż wracać do zapisu z tła, który nie działa.
- Punkt 16 na „nie, nagrywanie się psuje" → dopisz `.newDeviceAvailable` do
  `AudioSessionObserver` (zadanie 16, Step 1) — miejsce jest już opisane
  komentarzem w `AudioSessionObserver.swift:45`.
- Punkt 21 powyżej ~1500 MB → wróć do `chunkSeconds`; poniżej, jak wszystko
  wskazuje, nie ruszaj niczego.
