import Foundation
import Testing
@testable import CustomWhisperMobile

@Suite("DraftStore")
struct DraftStoreTests {

    /// Każdy test dostaje własną izolowaną instancję UserDefaults.
    private func makeStore() -> (DraftStore, UserDefaults) {
        let suite = "test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        return (DraftStore(defaults: defaults), defaults)
    }

    @Test("świeży magazyn nie ma szkicu")
    func emptyByDefault() {
        let (store, _) = makeStore()
        #expect(store.load() == nil)
    }

    @Test("zapisany szkic da się odczytać")
    func saveThenLoad() {
        let (store, _) = makeStore()
        store.save("dzień dobry")
        #expect(store.load() == "dzień dobry")
    }

    @Test("kolejny zapis nadpisuje poprzedni")
    func saveOverwrites() {
        let (store, _) = makeStore()
        store.save("pierwszy")
        store.save("drugi")
        #expect(store.load() == "drugi")
    }

    @Test("clear usuwa szkic")
    func clearRemoves() {
        let (store, _) = makeStore()
        store.save("do wyrzucenia")
        store.clear()
        #expect(store.load() == nil)
    }

    @Test("pusty tekst nie tworzy szkicu")
    func emptyTextIsNotADraft() {
        let (store, _) = makeStore()
        store.save("")
        #expect(store.load() == nil)
    }

    @Test("szkic przeżywa nową instancję na tych samych defaults")
    func survivesNewInstance() {
        let (store, defaults) = makeStore()
        store.save("przetrwaj")
        let reborn = DraftStore(defaults: defaults)
        #expect(reborn.load() == "przetrwaj")
    }
}
