import Testing
@testable import CustomWhisperMobile

@Suite("DictationState")
struct DictationStateTests {

    @Test("tylko recording jest stanem nagrywania")
    func recordingFlag() {
        #expect(DictationState.recording.isRecording)
        #expect(!DictationState.idle.isRecording)
        #expect(!DictationState.finalizing.isRecording)
    }

    @Test("modelUnavailable rozróżnia pobieranie od wczytywania")
    func modelUnavailableDistinguishes() {
        let download = DictationState.modelUnavailable(needsDownload: true)
        let load = DictationState.modelUnavailable(needsDownload: false)
        #expect(download != load)
        #expect(download.statusText == "Pobierz model")
        #expect(load.statusText == "Wczytaj model")
    }

    @Test("statusText opisuje pozostałe stany po polsku")
    func statusTexts() {
        #expect(DictationState.idle.statusText == "Gotowy")
        #expect(DictationState.recording.statusText == "Nagrywam…")
        #expect(DictationState.finalizing.statusText == "Kończę…")
        #expect(DictationState.preparingModel(0.5).statusText == "Przygotowuję model… 50%")
        #expect(DictationState.error("padło").statusText == "Błąd: padło")
    }
}
