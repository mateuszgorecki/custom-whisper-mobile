import Foundation
import SwiftData

/// Cienki adapter SwiftData. Istnieje po to, żeby koordynator nie musiał znać
/// `ModelContext` i dał się testować bez kontenera.
///
/// Zapis jest **synchroniczny**, nie odroczony do osobnego `Task`. Koordynator
/// woła go już z głównego aktora, a odroczenie kończyłoby się tym, że po swipe
/// oucie iOS zawiesza proces przed wykonaniem zadania i transkrypcja nie trafia
/// do historii — mimo że schowek już ją ma.
@MainActor
final class RecordStore: RecordStoring {

    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func save(text: String, audioDuration: TimeInterval) {
        context.insert(
            TranscriptionRecord(text: text, audioDuration: audioDuration)
        )
        try? context.save()
    }
}
