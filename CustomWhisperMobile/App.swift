import SwiftUI
import SwiftData
import UIKit

@main
struct CustomWhisperMobileApp: App {

    private let container: ModelContainer
    private let drafts = DraftStore()

    @State private var modelStore: ModelStore
    @State private var coordinator: DictationCoordinator

    @State private var sessionObserver: AudioSessionObserver?

    @Environment(\.scenePhase) private var scenePhase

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
                drafts: drafts,
                onPrepareModel: { Task { await prepareModel() } }
            )
            .task { start() }
            .onReceive(NotificationCenter.default.publisher(
                for: PendingDictationRequest.didRequestNotification
            )) { _ in
                handleActivation()
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.didReceiveMemoryWarningNotification
            )) { _ in
                Task {
                    // Koordynator najpierw ratuje tekst (migawka do schowka
                    // i szkicu), potem dokańcza i zjeżdża do
                    // `.modelUnavailable` — dopiero wtedy jest co wyładować.
                    await coordinator.handleMemoryPressure()
                    if case .modelUnavailable = coordinator.state {
                        modelStore.unload()
                    }
                }
            }
        }
        .modelContainer(container)
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                handleActivation()
            case .inactive:
                // OSTATNI moment, w którym iOS pozwala pisać do schowka.
                // Zmierzone na iPhonie 15: zapis wykonany już w `.background`
                // wraca z `PBErrorDomain Code=11`, nawet z ważnym zasobem tła.
                // Dlatego migawka leci tutaj, a nie razem z finalizacją.
                coordinator.snapshotToClipboard()
            case .background:
                // Kolejność jest tu kluczowa i NIE wolno jej upraszczać do
                // samego `Task { await coordinator.stop() }`. Ciało `Task` nie
                // rusza w tej samej turze pętli zdarzeń, a iOS może zawiesić
                // proces natychmiast po zejściu z pierwszego planu — wtedy nie
                // wykona się ani zasób tła, ani zapis do schowka, i po swipe
                // oucie użytkownik ma pusty schowek.
                //
                // Prolog jest synchroniczny i bierze zasób tła; dopiero pod
                // jego ochroną `stop()` dokańcza inferencję.
                dictationLog.notice("scenePhase: background")
                coordinator.beginFinalization()
                Task { await coordinator.stop() }
            default:
                break
            }
        }
    }

    private func handleActivation() {
        guard PendingDictationRequest.shared.consume() else { return }

        let modelWasOnDisk = modelStore.modelsExistOnDisk()
        Task {
            if !modelStore.isReady {
                await prepareModel()
                // Po świeżym pobraniu 600 MB nie zaczynamy nagrywać — od
                // stuknięcia w plecki minęły minuty. Ekran jest gotowy,
                // decyzja należy do użytkownika.
                guard modelWasOnDisk else { return }
            }
            guard modelStore.isReady else { return }
            await coordinator.toggle()
        }
    }

    private func start() {
        // Mostek postępu: bez niego stan `.preparingModel` nigdy nie występuje,
        // a 600 MB leci bez paska.
        modelStore.onProgress = { progress in
            coordinator.markPreparing(progress: progress)
        }

        // Obserwator przerwań instalujemy przed bramką gotowości modelu:
        // przerwania sesji audio nie mają nic wspólnego z tym, czy model jest
        // wczytany, a wpięcie ich za `guard` uzależniałoby obsługę połączenia
        // przychodzącego od stanu modelu.
        if sessionObserver == nil {
            let observer = AudioSessionObserver {
                await coordinator.stop()
            }
            observer.startObserving()
            sessionObserver = observer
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
