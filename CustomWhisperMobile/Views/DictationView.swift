import AVFoundation
import SwiftUI
import UIKit

struct DictationView: View {
    let coordinator: DictationCoordinator
    let modelStore: ModelStore
    let drafts: DraftStoring
    let onPrepareModel: () -> Void

    @Environment(\.scenePhase) private var scenePhase

    @State private var showHistory = false
    @State private var showCopied = false
    @State private var permission = MicrophoneTap.permissionStatus()
    @State private var recoveredDraft: String?
    @State private var showRecovery = false

    var body: some View {
        NavigationStack {
            content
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
                .task {
                    if let draft = drafts.load(), !draft.isEmpty {
                        recoveredDraft = draft
                        showRecovery = true
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    // Zgoda nadana w Ustawieniach ma być widoczna od razu po
                    // powrocie, bez restartu apki.
                    if phase == .active {
                        permission = MicrophoneTap.permissionStatus()
                    }
                }
                .alert(
                    "Niedokończone dyktowanie",
                    isPresented: $showRecovery,
                    presenting: recoveredDraft
                ) { draft in
                    Button("Skopiuj") {
                        UIPasteboard.general.string = draft
                        drafts.clear()
                        recoveredDraft = nil
                    }
                    Button("Odrzuć", role: .destructive) {
                        drafts.clear()
                        recoveredDraft = nil
                    }
                } message: { draft in
                    Text("Poprzednie dyktowanie nie zostało dokończone.\n\n\(draft.prefix(160))")
                }
        }
    }

    /// Zgoda jest ortogonalna do stanu dyktowania, więc sprawdzamy ją **przed**
    /// switchem. Wciśnięcie jej jako kolejnego `case` nie działa: klauzula
    /// `where` wiąże się w Swifcie tylko z ostatnim wzorcem listy, więc
    /// `case .idle, .recording, .finalizing where permission != .granted`
    /// skompilowałoby się i zadziałało wyłącznie dla `.finalizing`.
    @ViewBuilder
    private var content: some View {
        if permission != .granted, coordinator.state.needsMicrophone {
            PermissionGateView(isDenied: permission == .denied) {
                Task {
                    _ = await MicrophoneTap.requestPermission()
                    permission = MicrophoneTap.permissionStatus()
                }
            }
        } else {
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
                // starcie nagrywania jest normalny — przy oknie 11 s z fazy 0
                // to ~13 s. Musi wyglądać na czekanie, nie na zawieszenie,
                // stąd jawna zapowiedź zamiast samego migającego kursora.
                Text(coordinator.state.isRecording
                     ? "Słucham… pierwszy fragment tekstu pojawi się po kilkunastu sekundach mówienia."
                     : "Stuknij mikrofon albo dwa razy w plecki telefonu.")
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            } else {
                (Text(coordinator.confirmedText).foregroundStyle(.primary)
                 + Text(coordinator.volatileText.isEmpty
                        ? "" : " " + coordinator.volatileText)
                     .foregroundStyle(.secondary))
                    .font(.body)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    // Poza przyciskiem także menu z przytrzymania — to odruch,
                    // którego ludzie próbują pierwszy, zanim poszukają przycisku.
                    .contextMenu {
                        Button {
                            UIPasteboard.general.string = coordinator.displayText
                        } label: {
                            Label("Kopiuj całość", systemImage: "doc.on.doc")
                        }
                    }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var controls: some View {
        VStack(spacing: 16) {
            if coordinator.state.isRecording {
                LevelMeter(level: coordinator.level)
                    .frame(height: 6)
                    .padding(.horizontal, 40)
            }

            // Tekst po stopie jest już w schowku, ale nie zawsze — przerwana
            // finalizacja albo powrót do starego dyktowania zostawiają go tylko
            // na ekranie. Zaznaczanie całości palcem jest wtedy karą, więc
            // kopiowanie musi być jednym stuknięciem.
            if !coordinator.state.isRecording, !coordinator.displayText.isEmpty {
                Button {
                    UIPasteboard.general.string = coordinator.displayText
                    withAnimation { showCopied = true }
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        withAnimation { showCopied = false }
                    }
                } label: {
                    Label("Kopiuj tekst", systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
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
