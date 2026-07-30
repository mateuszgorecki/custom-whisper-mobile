import Foundation
import Testing
@testable import CustomWhisperMobile

@Suite("DownloadPolicy")
struct DownloadPolicyTests {

    private let modelBytes: Int64 = 600_000_000

    @Test("Wi-Fi, dużo miejsca → wolno pobierać")
    func happyPath() {
        let decision = DownloadPolicy.decide(
            freeBytes: 5_000_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: false, userAllowsExpensive: false
        )
        #expect(decision == .allowed)
    }

    @Test("brak sieci → offline")
    func noNetwork() {
        let decision = DownloadPolicy.decide(
            freeBytes: 5_000_000_000, requiredBytes: modelBytes,
            isReachable: false, isExpensive: false, userAllowsExpensive: false
        )
        #expect(decision == .offline)
    }

    @Test("komórka bez zgody → wstrzymaj")
    func cellularWithoutConsent() {
        let decision = DownloadPolicy.decide(
            freeBytes: 5_000_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: true, userAllowsExpensive: false
        )
        #expect(decision == .expensiveNetwork)
    }

    @Test("komórka ze zgodą → wolno pobierać")
    func cellularWithConsent() {
        let decision = DownloadPolicy.decide(
            freeBytes: 5_000_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: true, userAllowsExpensive: true
        )
        #expect(decision == .allowed)
    }

    @Test("za mało miejsca → policzony zapas na kompilację CoreML")
    func notEnoughSpace() {
        let decision = DownloadPolicy.decide(
            freeBytes: 700_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: false, userAllowsExpensive: false
        )
        #expect(decision == .notEnoughSpace(
            needBytes: 900_000_000, freeBytes: 700_000_000
        ))
    }

    @Test("brak miejsca ma pierwszeństwo nad pytaniem o komórkę")
    func spaceBeatsNetworkKind() {
        let decision = DownloadPolicy.decide(
            freeBytes: 100_000_000, requiredBytes: modelBytes,
            isReachable: true, isExpensive: true, userAllowsExpensive: true
        )
        #expect(decision == .notEnoughSpace(
            needBytes: 900_000_000, freeBytes: 100_000_000
        ))
    }
}
