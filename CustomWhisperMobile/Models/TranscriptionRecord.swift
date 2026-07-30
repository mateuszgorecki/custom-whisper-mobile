import Foundation
import SwiftData

@Model
final class TranscriptionRecord {
    var id: UUID
    var text: String
    var date: Date
    var audioDuration: TimeInterval
    var modelVersion: String

    init(
        text: String,
        audioDuration: TimeInterval,
        modelVersion: String = "v3",
        date: Date = Date()
    ) {
        self.id = UUID()
        self.text = text
        self.date = date
        self.audioDuration = audioDuration
        self.modelVersion = modelVersion
    }

    var formattedDate: String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    var formattedDuration: String {
        let total = Int(audioDuration)
        guard total >= 60 else { return "\(total) s" }
        let minutes = total / 60
        let seconds = total % 60
        return seconds == 0 ? "\(minutes) min" : "\(minutes) min \(seconds) s"
    }

    var textPreview: String {
        let limit = 122
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "…"
    }
}
