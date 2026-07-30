import SwiftUI
import UIKit

struct PermissionGateView: View {
    let isDenied: Bool
    let onRequest: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "mic.slash")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)

            Text("Potrzebny mikrofon")
                .font(.title2.weight(.semibold))

            Text(isDenied
                 ? "Dostęp do mikrofonu jest wyłączony. Włącz go w Ustawieniach, żeby dyktować."
                 : "Bez mikrofonu nie ma dyktowania. Nagranie nigdy nie opuszcza telefonu.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            if isDenied {
                Button("Otwórz Ustawienia") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else {
                Button("Zezwól na mikrofon", action: onRequest)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            }
        }
    }
}
