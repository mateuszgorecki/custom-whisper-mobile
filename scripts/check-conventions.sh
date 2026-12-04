#!/usr/bin/env bash
# Reguly repo sprawdzane maszynowo. Uzycie: scripts/check-conventions.sh [korzen-repo]
# Dziala na Linuksie i macOS (bash 3.2, grep, awk) — bez Xcode.
set -u
ROOT="${1:-$(git rev-parse --show-toplevel)}"
cd "$ROOT" || exit 2
fail=0
bad() { echo "BLAD [$1] $2" >&2; fail=1; }

# Linie kodu Swift bez komentarzy `//` i `///` (plik:numer:tresc).
code_lines() {
  awk '{ line=$0; sub(/^[ \t]+/, "", line); if (line ~ /^\/\//) next; print FILENAME ":" FNR ":" $0 }' "$@"
}
# Plik bez komentarzy (// i /* */), w jednej linii: wykrywa formy wieloliniowe i ignoruje komentarze.
FLATDIR=$(mktemp -d); export FLATDIR; trap 'rm -rf "$FLATDIR"' EXIT
# Jeden proces perl splaszcza wszystkie pliki Swift naraz (cache w $FLATDIR); flat() czyta z cache.
find CustomWhisperMobile CustomWhisperMobileTests -name '*.swift' 2>/dev/null | sort | xargs perl -0777 -e '
  for my $f (@ARGV) { open(my $h, "<", $f) or next; local $/; my $t = <$h>; close $h;
    $t =~ s{/\*.*?\*/}{ }gs; $t =~ s{(?<!:)//[^\n]*}{}g; $t =~ s/\s+/ /g;
    (my $n = $f) =~ s{/}{_}g; open(my $o, ">", "$ENV{FLATDIR}/$n") or die; print $o $t; close $o; }' 
flat() { local c="$FLATDIR/${1//\//_}"; [ -f "$c" ] && cat "$c"; }
# fhits <regex-ERE> <pliki...> — dopasowania w plikach po flat() (plik: dopasowanie).
fhits() {
  local re="$1" f; shift
  for f in "$@"; do flat "$f" | grep -oE "$re" | sed "s#^#$f: #" || true; done
}
swift_app() { find CustomWhisperMobile -name '*.swift' 2>/dev/null | sort; }
swift_tests() { find CustomWhisperMobileTests -name '*.swift' 2>/dev/null | sort; }
hits() { # hits <regex> <pliki...>
  local re="$1"; shift
  [ $# -gt 0 ] || return 0
  code_lines "$@" | grep -E "$re" || true
}

# [pin] FluidAudio przypiety dokladna wersja (exactVersion), nigdy zakres ani galaz.
pin_block=$(awk '/^packages:/{p=1;next} p && /^[^ #]/{p=0} p' project.yml)
fa_block=$(printf '%s\n' "$pin_block" | awk '/^  FluidAudio:/{f=1;next} f && /^  [^ ]/{f=0} f')
printf '%s\n' "$fa_block" | grep -Eq '^[[:space:]]+exactVersion:[[:space:]]*"?0\.7\.9"?[[:space:]]*$' \
  || bad pin "FluidAudio w project.yml musi miec dokladnie exactVersion: \"0.7.9\" (nowsze wydania: inny menedzer streamingu)"
printf '%s\n' "$fa_block" | grep -Eq '^[[:space:]]+url:[[:space:]]*"?https://github\.com/FluidInference/FluidAudio(\.git)?"?[[:space:]]*$' \
  || bad pin "FluidAudio w project.yml: url musi byc https://github.com/FluidInference/FluidAudio.git (nie fork)"
printf '%s\n' "$fa_block" | grep -Eq '^[[:space:]]+(from|majorVersion|minorVersion|version|branch|revision|upToNext[A-Za-z]*):' \
  && bad pin "FluidAudio w project.yml: zakres/galaz zamiast exactVersion"

# [deps] jedyna zaleznosc to FluidAudio — zadnej telemetrii ani SDK.
names=$(printf '%s\n' "$pin_block" | grep -E '^  [A-Za-z0-9_.-]+:[[:space:]]*$' | tr -d ' :')
[ "$names" = "FluidAudio" ] || bad deps "packages w project.yml: tylko FluidAudio (jest: $(echo $names))"
h=$(swift_app | xargs grep -nE '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?(Firebase|Sentry|Amplitude|Mixpanel|Crashlytics|Segment|PostHog|TelemetryDeck|Datadog|Bugsnag|AppsFlyer|Adjust|OneSignal)' 2>/dev/null || true)
[ -z "$h" ] || bad deps "import SDK analityczny: $h"

h=$(grep -nE '^[[:space:]]*-[[:space:]]*(framework|carthage|bundle):' project.yml 2>/dev/null || true)
[ -z "$h" ] || bad deps "project.yml: dolaczony framework spoza SwiftPM: $h"

# [net] zero sieci w kodzie apki poza pobraniem modelu przez FluidAudio.
h=$(fhits '\b(URLSession|URLRequest|NWConnection|WKWebView|CFNetwork|CFReadStream|CFHTTP|URLProtocol)\b|NSURLSession|NSURLConnection|\bAsyncImage\b|\bURLComponents\b|\b(String|Data|NSString|NSData)[[:space:]]*\([[:space:]]*contentsOf:' $(swift_app))
h2=$(fhits 'URL[[:space:]]*\([[:space:]]*string:[^)]*' $(swift_app) | grep -v 'UIApplication\.openSettingsURLString' || true)
h="$h$h2"
[ -z "$h" ] || bad net "kod apki laczy sie z siecia: $h"

# [bg] bez keyboard extension i bez UIBackgroundModes.
h=$(find . -path ./.git -prune -o -type f \( -name '*.plist' -o -name '*.entitlements' -o -name '*.xcconfig' -o -name 'project.yml' \) -print | xargs grep -nE 'UIBackgroundModes|NSExtensionPointIdentifier|NSExtension\b|keyboard-service|RequestsOpenAccess|BGTaskSchedulerPermittedIdentifiers' 2>/dev/null | grep -v '^[^:]*:[0-9]*:[[:space:]]*#' || true)
[ -z "$h" ] || bad bg "UIBackgroundModes / rozszerzenie klawiatury: $h"
h=$(grep -nE '^[[:space:]]+type:[[:space:]]*(app-extension|extensionkit-extension|xpc-service|watchapp|app-clip)' project.yml 2>/dev/null || true)
[ -z "$h" ] || bad bg "project.yml: target-rozszerzenie: $h"
h=$(grep -nE 'INFOPLIST_KEY_UIBackgroundModes|UIBackgroundModes' project.yml 2>/dev/null || true)
[ -z "$h" ] || bad bg "project.yml: UIBackgroundModes: $h"

# [v3] wylacznie model Parakeet v3 (v2 jest angielski).
h=$(fhits '\.v[0-9]+\b|\.tdtCtc110m' $(swift_app) | grep -vE '\.v3$' || true)
[ -z "$h" ] || bad v3 "model inny niz v3: $h"

# [coreml] domyslna konfiguracja CoreML z FluidAudio zostaje nietknieta.
h=$(hits 'MLModelConfiguration|computeUnits|\.cpuOnly|\.cpuAndGPU|MLComputeUnits' $(swift_app))
[ -z "$h" ] || bad coreml "wlasna konfiguracja CoreML: $h"

# [order] bufory audio: jeden uporzadkowany kanal. `.stream(` wolno wolac tylko w petli `for`
# (nie w osobnym Task na bufor) — najblizsza linia `Task`/`for` przed wywolaniem musi byc petla.
tmp_order=$(mktemp)
for f in $(swift_app); do
  awk -v F="$f" '
    { l=$0; sub(/^[ \t]+/, "", l); if (l ~ /^\/\//) { next } }
    /\.stream\(/ {
      if ($0 ~ /Task|DispatchQueue|\.async/) { print F ":" FNR ": " $0; next }
      if (last != "for") print F ":" FNR ": " $0
      next
    }
    /^[ \t]*(private |fileprivate |public |static |@MainActor |nonisolated )*func[ \t]/ { last="" }
    /for[ \t]+(await[ \t]+)?[^ \t]+[ \t]+in[ \t]/ && !/\.stream\(/ { last="for" }
    /(^|[^A-Za-z])Task(\.detached)?[ \t]*(\([^)]*\))?[ \t]*\{/ || /DispatchQueue.*async/ { last="task" }
  ' "$f"
done > "$tmp_order"
if [ -s "$tmp_order" ]; then bad order "stream() poza petla for w jednym Task: $(cat "$tmp_order")"; fi
rm -f "$tmp_order"
h=$(fhits '(addTask|async[[:space:]]+let)[^}]{0,200}\.stream[[:space:]]*\(' $(swift_app))
[ -z "$h" ] || bad order "stream() w addTask / async let (wspolbiezne wywolania): $h"
# jeden konsument: dokladnie jedno wywolanie `.stream(` w kodzie apki.
n=$(for f in $(swift_app); do flat "$f" | grep -oE '\.stream[[:space:]]*\(' || true; done | wc -l | tr -d ' ')
[ "$n" = 1 ] || bad order "oczekiwano dokladnie 1 wywolania .stream( (jeden konsument), jest $n"

# [copy] tap mikrofonu przekazuje dalej kopie bufora, nigdy bufor z installTap (pod zadna nazwa).
mt=CustomWhisperMobile/Services/MicrophoneTap.swift
if [ -f "$mt" ]; then
  mtf=$(flat "$mt")
  cv=$(printf '%s' "$mtf" | grep -oE '(let|var)[[:space:]]+[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=[[:space:]]*Self\.copy\(of:[[:space:]]*buffer\)' | head -1 | sed -E 's/^(let|var)[[:space:]]+([A-Za-z0-9_]+).*/\2/')
  [ -n "$cv" ] || bad copy "MicrophoneTap: brak kopii bufora (let X = Self.copy(of: buffer))"
  calls=$(printf '%s' "$mtf" | grep -oE 'onBuffer[[:space:]]*\([^)]*\)' || true)
  [ -n "$calls" ] || bad copy "MicrophoneTap: brak wywolania onBuffer(...)"
  printf '%s\n' "$calls" | while IFS= read -r c; do
    [ -z "$c" ] && continue
    a=$(printf '%s' "$c" | sed -E 's/^onBuffer[[:space:]]*\([[:space:]]*//; s/[[:space:]]*\)$//')
    [ "$a" = "$cv" ] || { echo "BLAD [copy] MicrophoneTap oddaje cos innego niz kopia ($cv): $c" >&2; echo 1 > "$tmp_order.copy"; }
  done
  [ -f "$tmp_order.copy" ] && { fail=1; rm -f "$tmp_order.copy"; }
fi

# [core] Core/ nie zna adapterow ani frameworkow sprzetowych — testowalny bez urzadzenia.
h=$(hits ':[0-9]+:[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?(UIKit|SwiftUI|SwiftData|FluidAudio|Network|AppIntents|CoreML)|\b(UIApplication|UIPasteboard|UserDefaults|MicrophoneTap|StreamingTranscriber|ModelStore|AVAudioEngine|AVAudioSession|ModelContext)\b' $(find CustomWhisperMobile/Core -name '*.swift' 2>/dev/null | sort))
[ -z "$h" ] || bad core "Core/ zalezy od adaptera/frameworku sprzetowego: $h"

# [iso] FluidAudio tylko w StreamingTranscriber i ModelStore; mikrofon i silnik nie znaja siebie.
h=$(swift_app | grep -vE '/(StreamingTranscriber|ModelStore)\.swift$' | xargs grep -nE '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?FluidAudio' 2>/dev/null || true)
[ -z "$h" ] || bad iso "import FluidAudio poza StreamingTranscriber/ModelStore: $h"
[ -f CustomWhisperMobile/Services/MicrophoneTap.swift ] && {
  h=$(hits '\b(Transcribing|StreamingTranscriber|StreamingAsrManager|AsrModels|DictationCoordinator)\b|:[0-9]+:[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?FluidAudio' CustomWhisperMobile/Services/MicrophoneTap.swift)
  [ -z "$h" ] || bad iso "MicrophoneTap zna silnik/koordynatora: $h"
}
[ -f CustomWhisperMobile/Services/StreamingTranscriber.swift ] && {
  h=$(hits '\b(AVAudioEngine|AVAudioSession|MicrophoneTap|AudioTapping|installTap)\b' CustomWhisperMobile/Services/StreamingTranscriber.swift)
  [ -z "$h" ] || bad iso "StreamingTranscriber zna mikrofon: $h"
}

# [backup] model wykluczony z backupu iCloud: przypisanie true ORAZ wywolanie funkcji.
ms=CustomWhisperMobile/Services/ModelStore.swift
msf=$(flat "$ms" 2>/dev/null)
printf '%s' "$msf" | grep -Eq 'isExcludedFromBackup[[:space:]]*=[[:space:]]*true' \
  || bad backup "ModelStore musi ustawiac isExcludedFromBackup = true"
fn=$(printf '%s' "$msf" | grep -oE 'func[[:space:]]+[A-Za-z0-9_]+[[:space:]]*\([^{]*\{[^{}]*isExcludedFromBackup[[:space:]]*=[[:space:]]*true' | head -1 | sed -E 's/^func[[:space:]]+([A-Za-z0-9_]+).*/\1/')
if [ -n "$fn" ]; then
  [ "$(printf '%s' "$msf" | grep -oE "$fn[[:space:]]*\(" | wc -l | tr -d ' ')" -ge 2 ] \
    || bad backup "ModelStore: $fn() jest zdefiniowana, ale nigdzie nie wolana"
fi

# [tests] testy w Swift Testing, nie XCTest.
h=$(hits '\bXCT[A-Za-z]*|import[[:space:]]+XCTest' $(swift_tests))
[ -z "$h" ] || bad tests "XCTest zamiast Swift Testing: $h"
for f in $(swift_tests); do
  grep -Eq '@Test|@Suite' "$f" && { grep -Eq '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?Testing' "$f" || bad tests "$f: @Test bez import Testing"; }
done

# [team] zespol podpisujacy tylko ze zmiennej srodowiskowej; projekt generowany, nie commitowany.
h=$(git ls-files 2>/dev/null | grep -vE '^(docs/|README\.md$|scripts/check-conventions\.test\.sh$)' | xargs grep -nIE '(DEVELOPMENT_TEAM|DevelopmentTeam|developmentTeam)[[:space:]"]*[:=][[:space:]"]*[A-Z0-9]{10}\b' 2>/dev/null || true)
[ -z "$h" ] || bad team "wpisany na stale Team ID: $h"
grep -Eq '^[[:space:]]+DEVELOPMENT_TEAM:[[:space:]]*\$\{XCODE_DEVELOPMENT_TEAM\}[[:space:]]*$' project.yml || bad team "project.yml: DEVELOPMENT_TEAM musi byc \${XCODE_DEVELOPMENT_TEAM}"
h=$(git ls-files 2>/dev/null | grep -E '\.xcodeproj(/|$)|\.xcworkspace(/|$)|xcuserdata' || true)
[ -z "$h" ] || bad team "commitowany projekt Xcode (generuje go xcodegen): $h"

[ "$fail" = 0 ] && echo "check-conventions: OK"
exit "$fail"
