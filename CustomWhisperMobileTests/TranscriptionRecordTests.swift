import Foundation
import Testing
@testable import CustomWhisperMobile

@Suite("TranscriptionRecord")
struct TranscriptionRecordTests {

    @Test("krótkie nagranie formatowane w sekundach")
    func shortDuration() {
        let record = TranscriptionRecord(text: "x", audioDuration: 42)
        #expect(record.formattedDuration == "42 s")
    }

    @Test("długie nagranie formatowane w minutach i sekundach")
    func longDuration() {
        let record = TranscriptionRecord(text: "x", audioDuration: 185)
        #expect(record.formattedDuration == "3 min 5 s")
    }

    @Test("równe minuty bez reszty sekund")
    func exactMinutes() {
        let record = TranscriptionRecord(text: "x", audioDuration: 120)
        #expect(record.formattedDuration == "2 min")
    }

    @Test("krótki tekst nie jest skracany")
    func shortPreview() {
        let record = TranscriptionRecord(text: "Krótkie zdanie.", audioDuration: 1)
        #expect(record.textPreview == "Krótkie zdanie.")
    }

    @Test("długi tekst skracany z wielokropkiem")
    func longPreview() {
        let long = String(repeating: "a", count: 200)
        let record = TranscriptionRecord(text: long, audioDuration: 1)
        #expect(record.textPreview.count == 123)
        #expect(record.textPreview.hasSuffix("…"))
    }

    @Test("domyślna wersja modelu to v3")
    func defaultModelVersion() {
        let record = TranscriptionRecord(text: "x", audioDuration: 1)
        #expect(record.modelVersion == "v3")
    }
}
