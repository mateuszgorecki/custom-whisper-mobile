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
                    Text("\(Int(progress * 100))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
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
