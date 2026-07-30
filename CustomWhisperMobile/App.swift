import SwiftUI
import SwiftData

@main
struct CustomWhisperMobileApp: App {

    private let container: ModelContainer
    private let drafts = DraftStore()

    @State private var modelStore: ModelStore
    @State private var coordinator: DictationCoordinator

    // @MainActor jest konieczne: ModelStore, DictationCoordinator i RecordStore
    // są izolowane do głównego aktora, a domyślny init struktury App nie jest.
    @MainActor
    init() {
        let container = try! ModelContainer(for: TranscriptionRecord.self)
        self.container = container

        // Jedna instancja, nie dwie — dlatego `modelStore` nie ma wartości
        // domyślnej przy deklaracji, tylko jest ustawiany tutaj.
        let store = ModelStore()
        _modelStore = State(initialValue: store)

        let transcriber = StreamingTranscriber(
            modelProvider: { @Sendable in await store.models }
        )
        _coordinator = State(initialValue: DictationCoordinator(
            tap: MicrophoneTap(),
            transcriber: transcriber,
            clipboard: Clipboard(),
            drafts: drafts,
            records: RecordStore(context: container.mainContext),
            background: BackgroundActivity()
        ))
    }

    var body: some Scene {
        WindowGroup {
            DictationView(
                coordinator: coordinator,
                modelStore: modelStore,
                onPrepareModel: { Task { await prepareModel() } }
            )
            .task { start() }
        }
        .modelContainer(container)
    }

    private func start() {
        // Mostek postępu: bez niego stan `.preparingModel` nigdy nie występuje,
        // a 600 MB leci bez paska.
        modelStore.onProgress = { progress in
            coordinator.markPreparing(progress: progress)
        }

        guard !modelStore.isReady else { return }

        // Model leżący na dysku wczytujemy sami — wczytanie trwa sekundy i nie
        // wymaga sieci, więc nie ma po co żądać stuknięcia.
        if modelStore.modelsExistOnDisk() {
            Task { await prepareModel() }
        } else {
            coordinator.markModelUnavailable(needsDownload: true)
        }
    }

    private func prepareModel() async {
        do {
            try await modelStore.prepare()
            coordinator.markModelReady()
        } catch {
            // `markModelUnavailable` nie pokazałoby powodu, a użytkownik musi
            // wiedzieć, czy to komórka, brak miejsca, czy brak sieci.
            coordinator.markError(error.localizedDescription)
        }
    }
}
