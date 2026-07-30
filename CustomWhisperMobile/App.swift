import SwiftUI

@main
struct CustomWhisperMobileApp: App {
    var body: some Scene {
        WindowGroup {
            Text(DictationState.idle.statusText)
        }
    }
}
