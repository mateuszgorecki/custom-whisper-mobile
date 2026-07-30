import Foundation

enum AppConstants {
    /// Rozmiar Parakeet TDT v3 na dysku, zmierzony w fazie 0.
    /// Używany do oszacowania postępu pobierania i do sprawdzenia miejsca —
    /// FluidAudio 0.7.9 nie wystawia postępu przez publiczne API `AsrModels`.
    ///
    /// Wartość zmierzona, nie szacowana: model jest o ~20% mniejszy, niż
    /// zakładał spec („około 600 MB"). Zawyżona stała dawałaby pasek postępu,
    /// który zatrzymuje się na ~80% i nigdy nie dochodzi do końca.
    static let expectedModelBytes: Int64 = 483_254_213

    /// Okno streamingu — wynik drabinki 3 → 5 → 11 z fazy 0.
    ///
    /// Plan zakładał, że wygra najniższa wartość (3 s), bo krótsze okno = mniej
    /// czekania na pierwszy tekst. Pomiar pokazał coś odwrotnego i to w dwóch
    /// wymiarach naraz:
    ///
    /// 1. **Opóźnienie rośnie przy krótszym oknie** (4,5 s → 5,9 s → 8,2 s
    ///    ponad czas rzeczywisty), bo każde okno przelicza lewy + prawy
    ///    kontekst. Przy 3 s to 7 s audio na każde 3 s postępu.
    /// 2. **Jakość spada**: na granicach okien duplikują się sylaby
    ///    („przekażą.żemy", „użytkownikami.ikami"). Im więcej granic, tym
    ///    więcej takich uszkodzeń.
    ///
    /// Cena 11 s to pierwszy tekst dopiero po ~13 s mówienia (11 s okna + 2 s
    /// prawego kontekstu) — dlatego wskaźnik poziomu i zapowiedź w
    /// `DictationView` mówią o „kilkunastu sekundach" i muszą żyć od pierwszej
    /// sekundy.
    ///
    /// Szczegóły: docs/superpowers/measurements/faza-0-spike.md
    ///
    /// ⚠️ Zmierzone na symulatorze (M3 Max, bez ANE) — iPhone 15 był
    /// niedostępny. Jakość i rozmiar modelu są wiążące, opóźnienie wymaga
    /// potwierdzenia na A16. Jeśli 11 s obleje bramkę na urządzeniu, **nie
    /// skracaj tej stałej** — to pogorszy opóźnienie. Tnij `rightContextSeconds`
    /// w `StreamingTranscriber`.
    static let streamingChunkSeconds: Double = 11.0
}
