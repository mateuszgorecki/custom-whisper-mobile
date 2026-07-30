import SwiftUI
import SwiftData

struct HistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \TranscriptionRecord.date, order: .reverse)
    private var records: [TranscriptionRecord]

    @State private var search = ""

    private var filtered: [TranscriptionRecord] {
        guard !search.isEmpty else { return records }
        return records.filter {
            $0.text.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if records.isEmpty {
                    ContentUnavailableView(
                        "Brak transkrypcji",
                        systemImage: "clock",
                        description: Text("Podyktowane teksty pojawią się tutaj.")
                    )
                } else if filtered.isEmpty {
                    ContentUnavailableView.search(text: search)
                } else {
                    list
                }
            }
            .navigationTitle("Historia")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Szukaj w transkrypcjach")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Gotowe") { dismiss() }
                }
            }
        }
    }

    private var list: some View {
        List {
            ForEach(filtered) { record in
                VStack(alignment: .leading, spacing: 6) {
                    Text(record.textPreview)
                        .font(.body)
                    HStack(spacing: 8) {
                        Text(record.formattedDate)
                        Text("·")
                        Text(record.formattedDuration)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
                .onTapGesture { UIPasteboard.general.string = record.text }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        context.delete(record)
                    } label: {
                        Label("Usuń", systemImage: "trash")
                    }
                }
                .swipeActions(edge: .leading) {
                    Button {
                        UIPasteboard.general.string = record.text
                    } label: {
                        Label("Kopiuj", systemImage: "doc.on.doc")
                    }
                    .tint(.blue)
                }
            }
        }
    }
}
