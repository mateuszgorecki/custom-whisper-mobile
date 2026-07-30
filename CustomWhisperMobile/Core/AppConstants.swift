import Foundation

enum AppConstants {
    /// Rozmiar Parakeet TDT v3 na dysku, zmierzony w fazie 0 na iPhonie 15.
    /// Używany do oszacowania postępu pobierania i do sprawdzenia miejsca —
    /// FluidAudio 0.7.9 nie wystawia postępu przez publiczne API `AsrModels`.
    ///
    /// ⚠️ WARTOŚĆ TYMCZASOWA — faza 0 nie została jeszcze wykonana (brak próbki
    /// audio i podłączonego iPhone'a). PODMIEŃ na zmierzoną wartość z
    /// docs/superpowers/measurements/faza-0-spike.md.
    static let expectedModelBytes: Int64 = 600_000_000

    /// Okno streamingu. Decyzja projektowa: **najniższa wartość, która
    /// przechodzi bramki fazy 0** — pierwszy tekst po ~5 s mówienia (3 s okna
    /// + 2 s prawego kontekstu) zamiast ~13 s przy domyślnym `.streaming`.
    ///
    /// Cena jest w mocy obliczeniowej: każde okno przelicza 2 s lewego
    /// kontekstu + 3 s właściwe + 2 s prawego, czyli 7 s audio na każde 3 s
    /// postępu.
    ///
    /// ⚠️ WARTOŚĆ TYMCZASOWA — faza 0 nie została jeszcze wykonana. Jeśli pomiar
    /// pokaże, że A16 tego nie wyrabia (opóźnienie ≥ 5 s na 60 s audio) albo że
    /// jakość polskiego wyraźnie spada — PODMIEŃ na 5.0, a w ostateczności na
    /// 11.0, zgodnie z drabinką z docs/superpowers/measurements/faza-0-spike.md.
    static let streamingChunkSeconds: Double = 3.0
}
