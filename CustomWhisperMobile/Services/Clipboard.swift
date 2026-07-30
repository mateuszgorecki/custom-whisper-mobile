import UIKit

/// Zapis do schowka systemowego. Bez testu jednostkowego — jedna linia
/// delegacji do UIKit; wartość testowa leży w `FakeClipboard` po stronie
/// koordynatora, gdzie sprawdzamy CO i W JAKIEJ KOLEJNOŚCI się zapisuje.
final class Clipboard: ClipboardWriting {
    func write(_ text: String) {
        UIPasteboard.general.string = text
    }
}
