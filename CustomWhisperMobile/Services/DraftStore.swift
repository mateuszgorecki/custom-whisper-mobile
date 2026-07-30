import Foundation

/// Trzyma tekst niedokończonego dyktowania, żeby ubicie apki w połowie
/// sześciominutowego nagrania nie kosztowało całej treści.
final class DraftStore: DraftStoring {

    private static let key = "pendingDictationDraft"
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func save(_ text: String) {
        guard !text.isEmpty else { return }
        defaults.set(text, forKey: Self.key)
    }

    func load() -> String? {
        guard let text = defaults.string(forKey: Self.key), !text.isEmpty else {
            return nil
        }
        return text
    }

    func clear() {
        defaults.removeObject(forKey: Self.key)
    }
}
