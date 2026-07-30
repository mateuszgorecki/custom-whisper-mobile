import SwiftUI

struct DictationView: View {
    let coordinator: DictationCoordinator
    let modelStore: ModelStore
    let onPrepareModel: () -> Void

    @State private var showHistory = false
    @State private var showCopied = false

    var body: some View {
        NavigationStack {
            Group {
                switch coordinator.state {
                case .modelUnavailable(let needsDownload):
                    gate(needsDownload: needsDownload, progress: 0,
                         isPreparing: false, errorMessage: nil)
                case .preparingModel(let progress):
                    gate(needsDownload: !modelStore.modelsExistOnDisk(),
                         progress: progress, isPreparing: true, errorMessage: nil)
                case .error(let message):
                    gate(needsDownload: !modelStore.modelsExistOnDisk(),
                         progress: 0, isPreparing: false, errorMessage: message)
                default:
                    dictationBody
                }
            }
            .navigationTitle("Dyktowanie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showHistory = true } label: {
                        Image(systemName: "clock.arrow.circlepath")
                    }
                }
            }
            .sheet(isPresented: $showHistory) { HistoryView() }
        }
    }

    private func gate(
        needsDownload: Bool, progress: Double,
        isPreparing: Bool, errorMessage: String?
    ) -> some View {
        ModelGateView(
            needsDownload: needsDownload,
            progress: progress,
            isPreparing: isPreparing,
            errorMessage: errorMessage,
            showExpensiveOverride: modelStore.needsExpensiveConsent,
            onPrepare: onPrepareModel,
            onPrepareOverCellular: {
                modelStore.allowsExpensiveNetwork = true
                onPrepareModel()
            }
        )
    }

    private var dictationBody: some View {
        VStack(spacing: 0) {
            transcriptArea
            Divider()
            controls
        }
        .overlay(alignment: .top) {
            if showCopied {
                Text("Skopiowano do schowka")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.thinMaterial, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: coordinator.state) { previous, current in
            guard previous == .finalizing, current == .idle,
                  !coordinator.displayText.isEmpty else { return }
            withAnimation { showCopied = true }
            Task {
                try? await Task.sleep(for: .seconds(2))
                withAnimation { showCopied = false }
            }
        }
    }

    private var transcriptArea: some View {
        ScrollView {
            if coordinator.displayText.isEmpty {
                // FluidAudio oddaje tekst całymi oknami, więc pusty ekran na
                // starcie nagrywania jest normalny — przy oknie 3 s to ~5 s.
                // Musi wyglądać na czekanie, nie na zawieszenie, stąd jawna
                // zapowiedź zamiast samego migającego kursora.
                Text(coordinator.state.isRecording
                     ? "Słucham… pierwszy fragment tekstu pojawi się po kilku sekundach mówienia."
                     : "Stuknij mikrofon albo dwa razy w plecki telefonu.")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else {
                // Potwierdzony tekst pełną mocą, tymczasowy przygaszony —
                // widać, który fragment może się jeszcze zmienić.
                (Text(coordinator.confirmedText).foregroundStyle(.primary)
                 + Text(coordinator.volatileText.isEmpty
                        ? "" : " " + coordinator.volatileText)
                     .foregroundStyle(.secondary))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 16) {
            // Wskaźnik poziomu jest jedyną oznaką życia przez pierwsze
            // kilkanaście sekund — dlatego widoczny od pierwszej chwili.
            if coordinator.state.isRecording {
                LevelMeter(level: coordinator.level)
                    .frame(height: 6)
                    .padding(.horizontal, 40)
            }

            Text(coordinator.state.statusText)
                .font(.footnote)
                .foregroundStyle(.secondary)

            Button {
                Task { await coordinator.toggle() }
            } label: {
                Image(systemName: coordinator.state.isRecording ? "stop.fill" : "mic.fill")
                    .font(.system(size: 30))
                    .frame(width: 78, height: 78)
                    .background(coordinator.state.isRecording ? Color.red : Color.accentColor,
                                in: Circle())
                    .foregroundStyle(.white)
            }
            .disabled(coordinator.state == .finalizing)
        }
        .padding(.vertical, 24)
    }
}

/// Prosty wskaźnik poziomu wejścia.
struct LevelMeter: View {
    let level: Float

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(Color.accentColor)
                    // RMS mowy rzadko przekracza 0,3 — skalujemy, żeby pasek żył.
                    .frame(width: geo.size.width * CGFloat(min(level * 3, 1)))
                    .animation(.linear(duration: 0.1), value: level)
            }
        }
    }
}
