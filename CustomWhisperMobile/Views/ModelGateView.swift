import SwiftUI

/// Ekran zastępczy na czas pobierania lub wczytywania modelu.
struct ModelGateView: View {
    let needsDownload: Bool
    let progress: Double
    let isPreparing: Bool
    let errorMessage: String?
    let showExpensiveOverride: Bool
    let onPrepare: () -> Void
    let onPrepareOverCellular: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: needsDownload ? "arrow.down.circle" : "cpu")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)

            Text(needsDownload ? "Model do pobrania" : "Model do wczytania")
                .font(.title2.weight(.semibold))

            Text(needsDownload
                 ? "Parakeet v3 zajmuje około 600 MB. Pobierz go raz przez Wi-Fi — potem wszystko dzieje się offline."
                 : "Pliki są już na telefonie. Wczytanie zajmie kilka sekund.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            if isPreparing {
                if needsDownload {
                    ProgressView(value: progress)
                        .padding(.horizontal, 48)
                    // Kręciołek obok procentów jest celowo redundantny: postęp
                    // pobierania szacujemy z rozmiarów plików, a ten szacunek
                    // może chwilowo stanąć (patrz `ModelStore.inFlightDownloadBytes`).
                    // Stojący pasek bez żadnego ruchu na ekranie wygląda jak
                    // zawieszona apka i prowokuje do zabicia jej w połowie
                    // pobierania 483 MB.
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("\(Int(progress * 100))% z ~483 MB")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Text("Duże pliki pobierają się w całości, więc pasek potrafi\nprzez chwilę stać w miejscu. To normalne.")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                } else {
                    ProgressView()
                }
            } else {
                Button(needsDownload ? "Pobierz model" : "Wczytaj model", action: onPrepare)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }

            // Domyślnie pobieramy tylko po Wi-Fi. Zgoda na komórkę jest jawna,
            // bo to 600 MB z pakietu danych.
            if showExpensiveOverride {
                Button("Pobierz mimo to przez komórkę", action: onPrepareOverCellular)
                    .font(.footnote)
            }
        }
    }
}
