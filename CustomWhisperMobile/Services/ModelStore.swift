import Foundation
import Network
import Observation
import FluidAudio

enum ModelStoreError: LocalizedError {
    case notEnoughSpace(needBytes: Int64, freeBytes: Int64)
    case expensiveNetwork
    case offline

    var errorDescription: String? {
        switch self {
        case .notEnoughSpace(let need, let free):
            let needMB = need / 1_000_000
            let freeMB = free / 1_000_000
            return "Za mało miejsca: potrzeba około \(needMB) MB, wolne \(freeMB) MB."
        case .expensiveNetwork:
            return "Jesteś na transmisji komórkowej. Model waży około 600 MB."
        case .offline:
            return "Brak połączenia z siecią. Model trzeba pobrać raz."
        }
    }
}

/// Pobiera i wczytuje Parakeet TDT v3.
///
/// FluidAudio 0.7.9 nie wystawia postępu pobierania — `DownloadUtils.ProgressHandler`
/// istnieje, ale ścieżka pobierania używa prywatnego handlera, który tylko
/// loguje. Postęp szacujemy więc, odpytując rozmiar katalogu docelowego co 0,5 s
/// i dzieląc przez zmierzoną stałą.
///
/// Uwaga na `DownloadUtils.loadModels`: po nieudanym pierwszym wczytaniu kasuje
/// katalog modelu i pobiera go ponownie. Awaria wczytania (np. przy presji
/// pamięci) może więc kosztować drugie 600 MB — to nie pętla w naszym kodzie.
@Observable
@MainActor
final class ModelStore {

    private(set) var models: AsrModels?
    private(set) var progress: Double = 0
    private(set) var isPreparing = false

    /// Jawna zgoda użytkownika na pobranie przez transmisję komórkową.
    /// Domyślnie wyłączona — spec obiecuje „domyślnie tylko Wi-Fi".
    var allowsExpensiveNetwork = false

    /// Ustawiane, gdy pobranie wstrzymała komórka. Bramka pokazuje wtedy
    /// przycisk „Pobierz mimo to", zamiast zostawiać użytkownika z komunikatem
    /// bez wyjścia.
    private(set) var needsExpensiveConsent = false

    /// Podłączany przez `App` do `DictationCoordinator.markPreparing(progress:)`.
    /// Bez tego mostka stan `.preparingModel` nigdy nie występuje i 600 MB leci
    /// bez paska postępu.
    var onProgress: (@MainActor (Double) -> Void)?

    var isReady: Bool { models != nil }

    private var pollTask: Task<Void, Never>?
    private var inFlight: Task<Void, Error>?
    private let monitor = NWPathMonitor()
    private var latestPath: NWPath?

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.latestPath = path }
        }
        monitor.start(queue: DispatchQueue.global(qos: .utility))
    }

    deinit {
        monitor.cancel()
    }

    private var cacheDirectory: URL {
        AsrModels.defaultCacheDirectory(for: .v3)
    }

    func modelsExistOnDisk() -> Bool {
        AsrModels.modelsExist(at: cacheDirectory, version: .v3)
    }

    /// Powtórne wywołanie w trakcie pobierania **dołącza się** do trwającego
    /// zadania, nie startuje drugiego pobrania 600 MB.
    func prepare() async throws {
        guard models == nil else { return }

        if let inFlight {
            try await inFlight.value
            return
        }

        let task = Task { try await self.run() }
        inFlight = task
        defer { inFlight = nil }
        try await task.value
    }

    func unload() {
        models = nil
        setProgress(0)
    }

    // MARK: - Prywatne

    private func run() async throws {
        let alreadyDownloaded = modelsExistOnDisk()
        needsExpensiveConsent = false

        if !alreadyDownloaded {
            let path = await waitForPath()
            let decision = DownloadPolicy.decide(
                freeBytes: Self.freeBytes(),
                requiredBytes: AppConstants.expectedModelBytes,
                // Gdy monitor nic nie powiedział, nie blokujemy użytkownika
                // własną niewiedzą — próbujemy pobrać.
                isReachable: path.map { $0.status == .satisfied } ?? true,
                isExpensive: path.map { $0.isExpensive || $0.isConstrained } ?? false,
                userAllowsExpensive: allowsExpensiveNetwork
            )

            switch decision {
            case .allowed:
                break
            case .offline:
                throw ModelStoreError.offline
            case .expensiveNetwork:
                needsExpensiveConsent = true
                throw ModelStoreError.expensiveNetwork
            case .notEnoughSpace(let need, let free):
                throw ModelStoreError.notEnoughSpace(needBytes: need, freeBytes: free)
            }
        }

        isPreparing = true
        setProgress(alreadyDownloaded ? 0 : 0.01)

        defer {
            isPreparing = false
            pollTask?.cancel()
            pollTask = nil
        }

        if !alreadyDownloaded { startPollingProgress() }

        models = try await AsrModels.downloadAndLoad(version: .v3)
        Self.excludeFromBackup(cacheDirectory)
        setProgress(1)
    }

    private func setProgress(_ value: Double) {
        progress = value
        onProgress?(value)
    }

    /// Poczekaj chwilę na pierwszą odpowiedź monitora sieci — `currentPath`
    /// zaraz po starcie potrafi zwracać `.requiresConnection`, co wyglądałoby
    /// jak brak internetu.
    private func waitForPath() async -> NWPath? {
        for _ in 0..<10 {
            if let latestPath { return latestPath }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return latestPath
    }

    private func startPollingProgress() {
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                let bytes = Self.directorySize(self.cacheDirectory)
                    + Self.inFlightDownloadBytes()
                let fraction = Double(bytes) / Double(AppConstants.expectedModelBytes)
                // Zatrzymaj się na 0,99 — jedynkę stawia dopiero udane wczytanie.
                self.setProgress(min(max(fraction, 0.01), 0.99))
            }
        }
    }

    /// Bajty pliku pobieranego właśnie przez URLSession.
    ///
    /// Bez tego pasek postępu stoi. `DownloadUtils.performChunkedDownload`
    /// (wbrew nazwie) woła `URLSession.download(for:)`, które pisze do własnego
    /// katalogu tymczasowego i przenosi plik do katalogu modelu **dopiero po
    /// pobraniu całości**. Ponieważ jeden plik — `Encoder.mlmodelc/weights/weight.bin`
    /// — to 424 MB z 483 MB, sumowanie samego katalogu modelu pokazuje 4% przez
    /// kilka minut, a potem skok na ~92%.
    ///
    /// `CFNetworkDownload_*.tmp` w `NSTemporaryDirectory()` to szczegół
    /// implementacyjny CFNetwork, nie API. Dlatego brak dopasowania **nie jest
    /// błędem**: wracamy wtedy do postępu liczonego po ukończonych plikach,
    /// czyli do zachowania sprzed tej poprawki.
    private static func inFlightDownloadBytes() -> Int64 {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        guard let items = try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }

        var total: Int64 = 0
        for file in items where file.lastPathComponent.hasPrefix("CFNetworkDownload") {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            total += Int64(size ?? 0)
        }
        return total
    }

    private static func freeBytes() -> Int64 {
        let url = URL.applicationSupportDirectory
        let values = try? url.resourceValues(
            forKeys: [.volumeAvailableCapacityForImportantUsageKey]
        )
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// 600 MB odtwarzalnego modelu nie ma czego szukać w backupie iCloud.
    private static func excludeFromBackup(_ url: URL) {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    private static func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileSizeKey]
        ) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            total += Int64(size ?? 0)
        }
        return total
    }
}
