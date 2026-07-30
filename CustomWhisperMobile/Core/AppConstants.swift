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

    /// Okno streamingu — wynik drabinki 3 → 5 → 11 zmierzonej na iPhonie 15.
    ///
    /// Plan zakładał, że wygra najniższa wartość, bo bramka opóźnienia odrzuci
    /// resztę. Na A16 **żadna konfiguracja jej nie oblewa** (4,0 / 4,0 / 3,9 s
    /// ponad czas rzeczywisty) — inferencja na ANE jest praktycznie darmowa
    /// względem czasu rzeczywistego, a mierzone sekundy to narzut harnessu.
    /// Bramka nie rozstrzyga więc niczego i jedynym realnym kryterium zostaje
    /// jakość.
    ///
    /// A jakość monotonicznie spada wraz ze skracaniem okna, i to w tekście
    /// z `finish()` — czyli w tym, co ląduje w schowku. Na granicach okien
    /// duplikują się sylaby: `przekażą.żemy`, `użytkownikami.ikami`,
    /// `dzisiaj.isiejszy`. ~7 takich usterek na 60 s przy 3 s wobec ~2 przy 11 s.
    ///
    /// Cena: pierwszy tekst dopiero po ~10,6 s mówienia, a dyktowanie krótsze
    /// niż ~13 s nie pokaże ani słowa aż do stopu. Dlatego wskaźnik poziomu
    /// musi żyć od pierwszej sekundy, a `DictationView` jawnie zapowiada
    /// „kilkanaście sekund".
    ///
    /// **Nie skracaj tej stałej, żeby przyspieszyć pierwszy tekst** — to kupuje
    /// responsywność za jakość finalnego tekstu. Tnij `rightContextSeconds`
    /// w `StreamingTranscriber`.
    ///
    /// Szczegóły: docs/superpowers/measurements/faza-0-spike.md
    static let streamingChunkSeconds: Double = 11.0
}
