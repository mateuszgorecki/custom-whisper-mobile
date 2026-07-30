# Faza 5 — lista kontrolna na urządzeniu

Data: — · iPhone 15, iOS 26.5.2

**Status: NIEWYKONANA.** Wymaga podłączonego iPhone'a 15 i wykonanej fazy 0.
Wypełnij podczas przechodzenia — kolumna „Wynik" to `tak` / `nie` + notatka.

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

Scenariusz 23 wywołaj tak: zacznij dyktować, poczekaj aż pojawi się potwierdzony
tekst (patrz punkt 6), ubij apkę przez Podgląd apek, uruchom ponownie.

Scenariusz 18 wywołaj tak: usuń model (odinstaluj i zainstaluj apkę), wyłącz
Wi-Fi, zostaw transmisję komórkową, stuknij „Pobierz model".

## Znalezione problemy

<lista>

## Decyzje wynikające z listy

- Punkt 10 na „nie, w schowku jest tylko migawka" → zapis do schowka z tła na
  tym iOS-ie nie działa; migawka jest jedyną ochroną i tak ma zostać.
- Punkt 16 na „nie, nagrywanie się psuje" → dopisz `.newDeviceAvailable` do
  `AudioSessionObserver` (zadanie 16, Step 1).
