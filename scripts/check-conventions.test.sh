#!/usr/bin/env bash
# Dowod czerwone/zielone dla scripts/check-conventions.sh: obecne drzewo przechodzi,
# kazda zlamana forma reguly pada z wlasciwym znacznikiem [regula].
# Wymaga GNU sed/cp (Linux); uruchamiany na stanowisku, nie na macOS.
set -u
SRC="$(git rev-parse --show-toplevel)"
CHECK="$SRC/scripts/check-conventions.sh"
BASE="$(mktemp -d)"
trap 'rm -rf "$BASE"' EXIT
pass=0; failed=0

fresh() { # kopia sledzonych plikow jako swiezego repo
  rm -rf "$BASE/t"; mkdir -p "$BASE/t"
  (cd "$SRC" && git ls-files -z | xargs -0 -I{} cp --parents {} "$BASE/t/" 2>/dev/null) || \
  (cd "$SRC" && git ls-files | while read -r f; do mkdir -p "$BASE/t/$(dirname "$f")"; cp "$f" "$BASE/t/$f"; done)
  (cd "$BASE/t" && git init -q . && git add -Af)
}
run() { (cd "$BASE/t" && git add -Af && bash "$CHECK" "$BASE/t" 2>&1); }

green() {
  fresh; out=$(run); rc=$?
  if [ $rc -eq 0 ]; then pass=$((pass+1)); echo "ZIELONE ok   $1"; else failed=$((failed+1)); echo "ZIELONE BLAD $1: $out"; fi
}
red() { # red <regula> <opis> <komenda mutacji w $BASE/t>
  local tag="$1" name="$2" mut="$3"
  fresh; (cd "$BASE/t" && eval "$mut")
  out=$(run); rc=$?
  if [ $rc -ne 0 ] && printf '%s' "$out" | grep -q "\[$tag\]"; then pass=$((pass+1)); echo "CZERWONE ok  [$tag] $name"
  else failed=$((failed+1)); echo "CZERWONE BLAD [$tag] $name (rc=$rc): $out"; fi
}
SW=CustomWhisperMobile
green "obecne drzewo"

# pin
red pin 'from: zamiast exactVersion'        "sed -i 's/exactVersion: \"0.7.9\"/from: \"0.7.9\"/' project.yml"
red pin 'upToNextMajorVersion'               "sed -i 's/exactVersion: \"0.7.9\"/upToNextMajorVersion: \"0.7.9\"/' project.yml"
red pin 'branch'                             "sed -i 's/exactVersion: \"0.7.9\"/branch: main/' project.yml"
red pin 'minorVersion'                       "sed -i 's/exactVersion: \"0.7.9\"/minorVersion: \"0.7.9\"/' project.yml"
red pin 'brak pinu'                          "sed -i '/exactVersion/d' project.yml"
red pin 'exactVersion + dodatkowy zakres'    "sed -i 's/^    exactVersion: \"0.7.9\"/    exactVersion: \"0.7.9\"\n    from: \"0.7.0\"/' project.yml"
red pin '0.8.0 (dokladna, ale nowsza)'       "sed -i 's/exactVersion: \"0.7.9\"/exactVersion: \"0.8.0\"/' project.yml"
# deps
red deps 'drugi pakiet'                      "sed -i 's/^targets:/  Sentry:\n    url: https:\/\/github.com\/getsentry\/sentry-cocoa.git\n    exactVersion: \"8.0.0\"\n\ntargets:/' project.yml"
red deps 'import Firebase'                   "sed -i '1i import FirebaseAnalytics' $SW/App.swift"
red deps 'import Sentry'                     "sed -i '1i import Sentry' $SW/Views/HistoryView.swift"
# net
red net 'URLSession.shared'                  "echo 'let t = URLSession.shared.dataTask(with: u)' >> $SW/Services/Clipboard.swift"
red net 'URLSession(configuration:)'         "echo 'let s = URLSession(configuration: .default)' >> $SW/Core/AppConstants.swift"
red net 'URLRequest'                         "echo 'let r = URLRequest(url: u)' >> $SW/Views/HistoryView.swift"
red net 'Data(contentsOf: https)'            "echo 'let d = try Data(contentsOf: URL(string: \"https://x.pl\")!)' >> $SW/Services/DraftStore.swift"
red net 'WKWebView'                          "echo 'let w = WKWebView()' >> $SW/Views/ModelGateView.swift"
red net 'NWConnection'                       "echo 'let c = NWConnection(host: \"a\", port: 80, using: .tcp)' >> $SW/Services/ModelStore.swift"
red net 'URL( wieloliniowe'                  "printf 'func u() {\n    let x = URL(\n        string: \"https://example.invalid/p\"\n    )\n}\n' >> $SW/Services/Clipboard.swift"
red net 'String(contentsOf: zmienna)'        "printf 'func v(_ endpoint: URL) { _ = try? String(contentsOf: endpoint, encoding: .utf8) }\n' >> $SW/Services/Clipboard.swift"
red net 'Data(contentsOf: zmienna)'          "printf 'func w(_ e: URL) { _ = try? Data(contentsOf: e) }\n' >> $SW/Services/Clipboard.swift"
red net 'String(\n contentsOf:'              "printf 'func y(_ e: URL) { _ = try? String(\n contentsOf: e) }\n' >> $SW/Services/Clipboard.swift"
red net 'URL(string: zmienna)'               "printf 'func z(_ s: String) { _ = URL(string: s) }\n' >> $SW/Services/Clipboard.swift"
# bg
red bg 'UIBackgroundModes w Info.plist'      "sed -i 's#<key>UILaunchScreen</key>#<key>UIBackgroundModes</key><array><string>audio</string></array><key>UILaunchScreen</key>#' $SW/Info.plist"
red bg 'INFOPLIST_KEY_UIBackgroundModes'     "sed -i 's/^        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon/        ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon\n        INFOPLIST_KEY_UIBackgroundModes: audio/' project.yml"
red bg 'target app-extension'                "printf '  Kbd:\n    type: app-extension\n    platform: iOS\n' >> project.yml"
red bg 'NSExtension w plist'                 "printf '<plist><dict><key>NSExtension</key><dict/></dict></plist>\n' > Kbd.plist"
red bg 'RequestsOpenAccess'                  "printf '<key>RequestsOpenAccess</key>\n' > $SW/Kbd.plist"
# v3
red v3 'AsrModelVersion.v2'                  "echo 'let v = AsrModelVersion.v2' >> $SW/Services/ModelStore.swift"
red v3 'downloadAndLoad(version: .v2)'       "sed -i 's/downloadAndLoad(version: .v3)/downloadAndLoad(version: .v2)/' $SW/Services/ModelStore.swift"
red v3 '.v2 z .v3 tylko w komentarzu'       "echo 'let c = AsrModels.defaultCacheDirectory(for: .v2) // formerly .v3' >> $SW/Services/ModelStore.swift"
red v3 '.v1 / .v4'                           "echo 'let c = AsrModels.defaultCacheDirectory(for: .v4)' >> $SW/Services/ModelStore.swift"
# coreml
red coreml 'MLModelConfiguration'            "echo 'let c = MLModelConfiguration()' >> $SW/Services/StreamingTranscriber.swift"
red coreml 'computeUnits'                    "echo 'cfg.computeUnits = .all' >> $SW/Services/ModelStore.swift"
red coreml '.cpuOnly'                        "echo 'let u: MLComputeUnits = .cpuOnly' >> $SW/Core/Contracts.swift"
# order
red order 'Task na bufor, jedna linia'       "sed -i 's/await engine.stream(buffer)/Task { await engine.stream(buffer) }/' $SW/Core/DictationCoordinator.swift"
red order 'Task wieloliniowy w onBuffer'     "printf 'func f(_ t: Transcribing, b: AVAudioPCMBuffer) {\n    Task {\n        await t.stream(b)\n    }\n}\n' >> $SW/Core/DictationCoordinator.swift"
red order 'Task.detached'                    "printf 'func g(_ t: Transcribing, b: AVAudioPCMBuffer) {\n    Task.detached {\n        await t.stream(b)\n    }\n}\n' >> $SW/Core/DictationCoordinator.swift"
red order 'petla for z Task w srodku'        "printf 'func h(_ t: Transcribing, bs: [AVAudioPCMBuffer]) {\n    for b in bs { Task { await t.stream(b) } }\n}\n' >> $SW/Core/DictationCoordinator.swift"
red order 'Task { @MainActor in } z petla pod' "printf 'func k(_ t: Transcribing, b: AVAudioPCMBuffer) {\n    Task { @MainActor in\n        await t.stream(b)\n    }\n}\n' >> $SW/Core/DictationCoordinator.swift"
red order 'stream bez petli'                 "printf 'func m(_ t: Transcribing, b: AVAudioPCMBuffer) async {\n    await t.stream(b)\n}\n' >> $SW/Core/DictationCoordinator.swift"
# copy
red copy 'onBuffer(buffer) bez kopii'        "sed -i 's/onBuffer(copy)/onBuffer(buffer)/' $SW/Services/MicrophoneTap.swift"
red copy 'onBuffer(\$0)'                    "sed -i 's/onBuffer(copy)/onBuffer(\$0)/' $SW/Services/MicrophoneTap.swift"
red copy 'brak wywolania copy(of:)'          "sed -i 's/Self.copy(of: buffer)/nil as AVAudioPCMBuffer?/' $SW/Services/MicrophoneTap.swift"
red order 'drugi konsument petla for await'  "printf 'func two(_ engine: Transcribing, _ buffers: AsyncStream<AVAudioPCMBuffer>) {\n    Task {\n        for await buffer in buffers {\n            await engine.stream(buffer)\n        }\n    }\n}\n' >> $SW/Core/DictationCoordinator.swift"
red copy 'oryginal pod inna nazwa'           "sed -i 's/onBuffer(copy)/let borrowed = buffer; onBuffer(borrowed)/' $SW/Services/MicrophoneTap.swift"
red copy 'onBuffer(copy ?? buffer)'          "sed -i 's/onBuffer(copy)/onBuffer(Optional(copy) ?? buffer)/' $SW/Services/MicrophoneTap.swift"
red copy 'kopia + drugie onBuffer(buffer)'   "sed -i 's/            onBuffer(copy)/            onBuffer(copy)\n            onBuffer(buffer)/' $SW/Services/MicrophoneTap.swift"
red order 'async let w petli'                "printf 'func al(_ engine: Transcribing, _ buffers: AsyncStream<AVAudioPCMBuffer>) async {\n    for await buffer in buffers {\n        async let _ = engine.stream(buffer)\n    }\n}\n' >> $SW/Services/Clipboard.swift"
red order 'group.addTask'                    "printf 'func gt(_ engine: Transcribing, _ b: AVAudioPCMBuffer) async {\n    await withTaskGroup(of: Void.self) { group in\n        group.addTask { await engine.stream(b) }\n    }\n}\n' >> $SW/Services/Clipboard.swift"
red net 'AsyncImage'                         "echo 'let a = AsyncImage(url: nil)' >> $SW/Views/HistoryView.swift"
red net 'NSURLConnection'                    "echo 'let c = NSURLConnection()' >> $SW/Services/Clipboard.swift"
red net 'URLComponents'                      "echo 'let c = URLComponents()' >> $SW/Services/Clipboard.swift"
red deps 'framework vendorowany'             "sed -i 's/^    dependencies:/    dependencies:\n      - framework: Vendor\/Sentry.xcframework/' project.yml"
red pin 'fork FluidAudio z poprawna wersja'  "sed -i 's#FluidInference/FluidAudio.git#evil/FluidAudio.git#' project.yml"
red iso '@preconcurrency import FluidAudio w widoku' "sed -i '1i @preconcurrency import FluidAudio' $SW/Views/DictationView.swift"
red iso '@preconcurrency import FluidAudio w Core'   "sed -i '1i @preconcurrency import FluidAudio' $SW/Core/Contracts.swift"
red iso '@preconcurrency import FluidAudio w MicrophoneTap' "sed -i '1i @preconcurrency import FluidAudio' $SW/Services/MicrophoneTap.swift"
red iso 'import struct FluidAudio.AsrModels'  "sed -i '1i import struct FluidAudio.AsrModels' $SW/Views/HistoryView.swift"
red core '@preconcurrency import UIKit w Core' "sed -i '1i @preconcurrency import UIKit' $SW/Core/DictationState.swift"
red core '@_exported import SwiftUI w Core'   "sed -i '1i @_exported import SwiftUI' $SW/Core/DictationState.swift"
red core 'import class UIKit.UIApplication w Core' "sed -i '1i import class UIKit.UIApplication' $SW/Core/DictationState.swift"
red deps '@preconcurrency import Sentry'      "sed -i '1i @preconcurrency import Sentry' $SW/Views/HistoryView.swift"
# core
red core 'import UIKit w Core'               "sed -i '1i import UIKit' $SW/Core/DictationState.swift"
red core 'UserDefaults w Core'               "echo 'let d = UserDefaults.standard' >> $SW/Core/TranscriptUpdate.swift"
red core 'konkretny MicrophoneTap w Core'    "echo 'let m = MicrophoneTap()' >> $SW/Core/Contracts.swift"
red core 'import SwiftData w Core'           "sed -i '1i import SwiftData' $SW/Core/DownloadPolicy.swift"
red core 'UIPasteboard w koordynatorze'      "echo 'let p = UIPasteboard.general' >> $SW/Core/DictationCoordinator.swift"
# iso
red iso 'import FluidAudio w widoku'         "sed -i '1i import FluidAudio' $SW/Views/DictationView.swift"
red iso 'import FluidAudio w Core'           "sed -i '1i import FluidAudio' $SW/Core/Contracts.swift"
red iso 'MicrophoneTap zna Transcribing'     "echo 'let t: Transcribing? = nil' >> $SW/Services/MicrophoneTap.swift"
red iso 'MicrophoneTap importuje FluidAudio' "sed -i '1i import FluidAudio' $SW/Services/MicrophoneTap.swift"
red iso 'StreamingTranscriber zna AVAudioEngine' "echo 'let e = AVAudioEngine()' >> $SW/Services/StreamingTranscriber.swift"
red iso 'StreamingTranscriber zna MicrophoneTap'  "echo 'let m: MicrophoneTap? = nil' >> $SW/Services/StreamingTranscriber.swift"
# backup
red backup '= false'                         "sed -i 's/isExcludedFromBackup = true/isExcludedFromBackup = false/' $SW/Services/ModelStore.swift"
red backup 'zakomentowane'                   "sed -i 's#^\\( *\\)values.isExcludedFromBackup = true#\\1// values.isExcludedFromBackup = true#' $SW/Services/ModelStore.swift"
red backup 'usuniete'                        "sed -i '/isExcludedFromBackup/d' $SW/Services/ModelStore.swift"
red backup 'wywolanie funkcji usuniete'       "sed -i '/Self.excludeFromBackup(cacheDirectory)/d' $SW/Services/ModelStore.swift"
red backup 'wywolanie w komentarzu'          "sed -i 's#^\\( *\\)Self.excludeFromBackup(cacheDirectory)#\\1// Self.excludeFromBackup(cacheDirectory)#' $SW/Services/ModelStore.swift"
# tests
red tests 'import XCTest'                    "sed -i 's/^import Testing/import XCTest/' CustomWhisperMobileTests/DraftStoreTests.swift"
red tests 'XCTAssertEqual'                   "echo 'func t() { XCTAssertEqual(1, 1) }' >> CustomWhisperMobileTests/Fakes.swift"
red tests '@Test bez import Testing'         "sed -i '/^import Testing/d' CustomWhisperMobileTests/DownloadPolicyTests.swift"
# team
red team 'literal w project.yml'             "sed -i 's/DEVELOPMENT_TEAM: \${XCODE_DEVELOPMENT_TEAM}/DEVELOPMENT_TEAM: ABCDE12345/' project.yml"
red team 'literal w cudzyslowie'             "sed -i 's/DEVELOPMENT_TEAM: \${XCODE_DEVELOPMENT_TEAM}/DEVELOPMENT_TEAM: \"ABCDE12345\"/' project.yml"
red team 'xcconfig'                          "echo 'DEVELOPMENT_TEAM = ABCDE12345' > Local.xcconfig"
red team 'pbxproj DevelopmentTeam'           "mkdir -p X.xcodeproj && echo 'DevelopmentTeam = ABCDE12345;' > X.xcodeproj/project.pbxproj"
red team 'brak zmiennej w project.yml'       "sed -i '/DEVELOPMENT_TEAM/d' project.yml"
red team 'commitowany .xcodeproj'            "mkdir -p X.xcodeproj && echo x > X.xcodeproj/project.pbxproj"

echo "---- zielone/czerwone przypadki ok: $pass, bledy: $failed"
[ "$failed" = 0 ]
