#!/usr/bin/env bash
# Grep-based guardrail check for the Spokane 19th Hole & Caddie repo (see TEAM.md section 2).
# Run from anywhere: scripts/guardrail-check.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# Forbidden third-party golf brand names (GPS/scoring apps, swing-analysis and launch-monitor brands, voice-dictation
# tools, and OSL's own reference app, spaced and unspaced variants), stored encoded so they never appear in a source file.
BRAND_PATTERNS_B64='MTggP2JpcmRpZXN8Z29sZnNob3R8YXJjY29zfHRoZSA/Z3JpbnR8aG9sZTE5fGdvbGYgP2xvZ2l4fGdvbGZub3d8c2t5ID9jYWRkaWV8c3dpbmd1fGdvbGZbIC1dP3BhZHxnb2xmWyAtXT9idWRkeXxnaW1tZSBnb2xmfHNob3RbIC1dP3Njb3BlfGdvbGYgZ2VuaXVzfGdvbGZtYXRjaHxnb2xmWyAtXT9raXR8Z3Jhc3N5fHRyYWNrID9tYW58ZmxpZ2h0ID9zY29wZXxyYXBzb2RvfHNreSA/dHJha3xzcG9ydHNib3h8aHVkbCB0ZWNobmlxdWV8Z29sZiA/dGVjfGZvcmVzaWdodCBzcG9ydHN8XGJtZXZvXGJ8Z2FybWluIGFwcHJvYWNofGFpIGdvbGYgY2FkZGll'
BRAND_PATTERN="$(printf '%s' "$BRAND_PATTERNS_B64" | base64 -d)"
# OSL's own reference app and a voice-dictation tool, encoded the same way. db/migrations is excluded from this second
# scan only: shipped migrations are immutable and one comment there says "the match" in the ordinary sense.
REFERENCE_PATTERNS_B64='dGhlWyAtXW1hdGNofHRoZW1hdGNofGVhZ2xlID9leWV8d2lzcHI='
REFERENCE_PATTERN="$(printf '%s' "$REFERENCE_PATTERNS_B64" | base64 -d)"

CODE_PATHS=(Packages/SpokaneGolfCore/Sources Packages/SpokaneGolfCore/Tests Packages/SpokaneGolfCore/Package.swift App project.yml db scripts server/src server/tests server/package.json web android)
CODE_INCLUDES=(--include='*.swift' --include='*.yml' --include='*.plist' --include='*.entitlements' --include='*.sql' --include='*.sh' --include='*.py' --include='*.ts' --include='*.json'
  --include='*.js' --include='*.html' --include='*.css' --include='*.webmanifest' --include='*.kt' --include='*.kts' --include='*.xml' --include='*.toml')
# This script names the patterns it looks for, so it never scans itself.
CODE_EXCLUDES=(--exclude=guardrail-check.sh)
# Generated folders (Gradle output and caches under android/, installed packages under web/) are dropped after grep, by
# path, so a directory that merely shares the name (App/.../build, say) is still scanned.
drop_generated() { grep -vE '^(\./)?(android/(.*/)?(build|\.gradle|node_modules)|web/(.*/)?node_modules)/'; }
# App code only (no network APIs at all); scripts/ legitimately fetch public data at build time, outside the app.
APP_PATHS=(Packages/SpokaneGolfCore/Sources App project.yml)

failures=0

check_code() {
  local label="$1" pattern="$2" hits
  # Comment-only lines in SQL and shell/Python (for example "-- no SQLite blobs") document a rule; they do not break it.
  hits="$(grep -rInE "${CODE_INCLUDES[@]}" "${CODE_EXCLUDES[@]}" -e "$pattern" "${CODE_PATHS[@]}" 2>/dev/null | drop_generated \
    | grep -vE '\.sql:[0-9]+:[[:space:]]*--|\.(sh|py):[0-9]+:[[:space:]]*#')"
  if [ -n "$hits" ]; then
    echo "FAIL: $label"
    echo "$hits" | sed 's/^/  /'
    failures=$((failures + 1))
  else
    echo "ok:   $label"
  fi
}

# XCUIScreen.main (the UI-test screenshot API) is allowed; app code must never size from UIScreen.main.
check_code "no UIScreen.main"                     '(^|[^A-Za-z_])UIScreen\.main'
check_app() {
  local label="$1" pattern="$2" hits
  hits="$(grep -rInE "${CODE_INCLUDES[@]}" -e "$pattern" "${APP_PATHS[@]}" 2>/dev/null)"
  if [ -n "$hits" ]; then
    echo "FAIL: $label"
    echo "$hits" | sed 's/^/  /'
    failures=$((failures + 1))
  else
    echo "ok:   $label"
  fi
}
# Scoped platform-framework allowlist (TEAM.md section 2, v0.2). Location, speech, audio-session and App Intents code may
# live only in these three app folders. Everywhere else, including SpokaneGolfCore, these frameworks fail the check.
SCOPED_DIRS_REGEX='^App/Spokane19thHoleCaddie/(Voice|Location|Intents)/'
check_scoped() {
  local label="$1" pattern="$2" extra_dir="${3:-}" hits
  hits="$(grep -rInE "${CODE_INCLUDES[@]}" "${CODE_EXCLUDES[@]}" -e "$pattern" "${CODE_PATHS[@]}" 2>/dev/null | drop_generated \
    | grep -vE '\.sql:[0-9]+:[[:space:]]*--|\.(sh|py):[0-9]+:[[:space:]]*#' | grep -vE "$SCOPED_DIRS_REGEX")"
  if [ -n "$extra_dir" ]; then hits="$(printf '%s\n' "$hits" | grep -vE "^App/Spokane19thHoleCaddie/${extra_dir}/" | sed '/^$/d')"; fi
  if [ -n "${4:-}" ]; then hits="$(printf '%s\n' "$hits" | grep -vE "$4" | sed '/^$/d')"; fi
  if [ -n "$hits" ]; then
    echo "FAIL: $label"
    echo "$hits" | sed 's/^/  /'
    failures=$((failures + 1))
  else
    echo "ok:   $label"
  fi
}
# Proposed amendment (feat/realistic-hole-view, needs Dale and CTO sign-off before merge): the satellite hole view may
# name the plain coordinate value type MapKit draws with (CLLocationCoordinate2D) in that one file. It is a latitude and
# longitude pair, not location access; every other CoreLocation symbol there still fails, and the check below fails the
# file if it ever shows or asks for the golfer's position.
SATELLITE_COORDINATE_ONLY='^App/Spokane19thHoleCaddie/SurveySatelliteHoleView\.swift:[0-9]+:'
check_scoped "CoreLocation only in App/.../Location"      'CoreLocation|CLLocationManager|CLGeocoder|CLLocation([^C]|C[^o]|$)' '' "$SATELLITE_COORDINATE_ONLY"
check_scoped "CoreLocation coordinates only in App/.../Location or the satellite view" 'CLLocationCoordinate2D' '' "$SATELLITE_COORDINATE_ONLY"
satellite_hits="$(grep -nE 'CoreLocation|CLLocationManager|CLGeocoder|CLLocation([^C]|C[^o]|$)|UserAnnotation|showsUserLocation|MapUserLocationButton|userTrackingMode|requestWhenInUse|requestAlways' App/Spokane19thHoleCaddie/SurveySatelliteHoleView.swift 2>/dev/null)"
if [ -n "$satellite_hits" ]; then
  echo "FAIL: satellite hole view never shows or asks for the golfer's location"
  echo "$satellite_hits" | sed 's/^/  /'
  failures=$((failures + 1))
else
  echo "ok:   satellite hole view never shows or asks for the golfer's location"
fi
check_scoped "Speech only in App/.../Voice"               'import[[:space:]]+Speech|SFSpeech'
check_scoped "AVAudio and speech synthesis only in App/.../Voice" 'import[[:space:]]+AVFAudio|AVAudio|AVSpeechSynthesizer'
# AVFoundation also reads video frames for Swing Coach (no audio), so that one folder may import it as well.
check_scoped "AVFoundation only in App/.../Voice or SwingCoach" 'import[[:space:]]+AVFoundation' 'SwingCoach'
# Photos and AVKit replay the golfer's own clip from the library by its saved identifier (Swing Coach only, no network).
check_scoped "Photos and AVKit only in SwingCoach"       'import[[:space:]]+(Photos|AVKit)\b' 'SwingCoach'
check_scoped "AppIntents only in App/.../Intents"         'import[[:space:]]+AppIntents|AppShortcutsProvider|AppIntent\b'
# Phase 0 shared API (Dale-approved 2026-12-13): the iOS sync client may use URLSession and URLRequest, but only inside
# App/Spokane19thHoleCaddie/Sync/. Everywhere else, including SpokaneGolfCore, they still fail. Web sockets, web views,
# Network.framework, openURL and the other network APIs stay blocked everywhere, Sync included.
SYNC_DIR_REGEX='^App/Spokane19thHoleCaddie/Sync/'
sync_hits="$(grep -rInE "${CODE_INCLUDES[@]}" "${CODE_EXCLUDES[@]}" -e 'URLSession|URLRequest|FoundationNetworking' "${CODE_PATHS[@]}" 2>/dev/null | drop_generated \
  | grep -vE '\.sql:[0-9]+:[[:space:]]*--|\.(sh|py):[0-9]+:[[:space:]]*#' | grep -vE "$SYNC_DIR_REGEX")"
if [ -n "$sync_hits" ]; then
  echo "FAIL: URLSession and URLRequest only in App/.../Sync"
  echo "$sync_hits" | sed 's/^/  /'
  failures=$((failures + 1))
else
  echo "ok:   URLSession and URLRequest only in App/.../Sync"
fi
check_app  "no other network APIs in app code (Sync included)" 'import[[:space:]]+Network\b|WKWebView|import[[:space:]]+WebKit|openURL|(^|[^A-Za-z_])Link\(|NWConnection|URLSessionWebSocketTask|UIApplication\.shared\.open|NSURLConnection|CFNetwork'
# Data(contentsOf:) can fetch a remote URL, so app code may use it only in the core stores that read a local file URL
# (ProfileStore and ShotJournal) and in unit tests that read a temporary file. Any other use fails.
data_hits="$(grep -rInE "${CODE_INCLUDES[@]}" -e 'Data\(contentsOf' "${APP_PATHS[@]}" 2>/dev/null \
  | grep -vE '^Packages/SpokaneGolfCore/Sources/SpokaneGolfCore/(Profile/ProfileStore|Journal/ShotJournal|SwingCoach/SwingHistory)\.swift:|^App/Spokane19thHoleCaddieTests/')"
if [ -n "$data_hits" ]; then
  echo "FAIL: Data(contentsOf:) only on local file URLs in ProfileStore, ShotJournal and SwingHistory"
  echo "$data_hits" | sed 's/^/  /'
  failures=$((failures + 1))
else
  echo "ok:   Data(contentsOf:) only on local file URLs in ProfileStore, ShotJournal and SwingHistory"
fi
# SQL and docs may say "no SQLite"; only real use (a .sqlite file, sqlite3 calls, import SQLite) fails.
check_code "no SQLite"                            'import[[:space:]]+SQLite|sqlite3|\.sqlite\b|SQLite\.swift'
check_code "no gcos_app_snapshot"                 'gcos_app_snapshot'
check_code "no floating point cents fields"       '[A-Za-z_]*[Cc]ents[A-Za-z_]*[[:space:]]*:[[:space:]]*(Double|Float|CGFloat|Decimal)\b|(Double|Float|CGFloat|Decimal)\b[^\n]*[Cc]ents[[:space:]]*(=|:)'
# Kotlin (val stakeCents: Double, var cents = 0.0, toDouble()) and JavaScript (parseFloat, Number(x) * 100, .toFixed money).
check_code "no floating point cents in Kotlin and JS" '(val|var)[[:space:]]+[A-Za-z_]*[Cc]ents[A-Za-z_]*[[:space:]]*(:[[:space:]]*(Double|Float)\b|=[[:space:]]*[0-9]+\.[0-9])|[Cc]ents[A-Za-z_]*\.toDouble\(|[Dd]ollars?[A-Za-z_]*\.toDouble\(|[Cc]ents[A-Za-z_]*[[:space:]]*=[[:space:]]*parseFloat\(|\*[[:space:]]*100\b[^;]*(parseFloat|Number\()|(parseFloat|Number)\([^)]*\)[[:space:]]*\*[[:space:]]*100\b|Math\.round\([^)]*\*[[:space:]]*100\)'

# Phase 1 (Dale-approved 2026-12-13): web/ (zero-install PWA) and android/ (Kotlin, Jetpack Compose).
# The web client may call only same-origin relative paths: no absolute URL anywhere in web code, and no float money math.
web_check() {
  local label="$1" pattern="$2" hits
  hits="$(grep -rInE --include='*.js' --include='*.html' --include='*.css' --include='*.webmanifest' --exclude-dir=node_modules -e "$pattern" web 2>/dev/null)"
  if [ -n "$hits" ]; then
    echo "FAIL: $label"
    echo "$hits" | sed 's/^/  /'
    failures=$((failures + 1))
  else
    echo "ok:   $label"
  fi
}
web_check "web: no absolute http(s) or protocol-relative URLs"      'https?://|(^|[^:A-Za-z])//[A-Za-z0-9.-]+\.[a-z]{2,}[/"'"'"'[:space:]]|wss?://'
web_check "web: network calls only to same-origin relative paths"   '(fetch|importScripts|EventSource|WebSocket|XMLHttpRequest[^;]*open)[[:space:]]*\([[:space:]]*["'"'"'`]?(https?:|wss?:|//)|new[[:space:]]+(WebSocket|EventSource)\('"'"'|navigator\.sendBeacon'
web_check "web: no parseFloat, Number()*100 or toFixed money math"           'parseFloat|(Number|parseInt)\([^)]*\)[[:space:]]*\*[[:space:]]*100\b|toFixed\('
android_check() {
  local label="$1" pattern="$2" hits
  hits="$(grep -rInE --include='*.kt' --include='*.kts' --include='*.xml' --include='*.toml' --include='*.java' --include='*.properties' --exclude-dir=build --exclude-dir=.gradle --exclude-dir=node_modules -e "$pattern" android 2>/dev/null \
    | grep -vE '\.(kts?|java):[0-9]+:[[:space:]]*(//|\*|/\*)')"
  if [ -n "$hits" ]; then
    echo "FAIL: $label"
    echo "$hits" | sed 's/^/  /'
    failures=$((failures + 1))
  else
    echo "ok:   $label"
  fi
}
android_check "android: no WebView"                                  'WebView|android\.webkit|CustomTabs|androidx\.browser|loadUrl\('
android_check "android: no Play billing or in-app purchase"          'com\.android\.billingclient|BillingClient|play-services-wallet|in-app-billing|com\.android\.vending\.BILLING|InAppPurchase'
# Narrow exception (satellite hole view, 2026-12-17; needs Dale + CTO sign-off before merge, like the iOS coordinate
# exception): the map SDK for Android (play-services-maps) and its Compose wrapper (maps-compose) may appear only in the
# app's ui/survey folder, the version catalog and the app build file, and only for those two libraries. Any other Play
# services library (location, analytics, Firebase, ads, ...) fails there too, and these two fail anywhere else.
MAPS_SDK_PATTERN='com\.google\.firebase|firebase-|crashlytics|com\.google\.android\.gms|play-services|google-services|com\.google\.android\.play|mixpanel|amplitude|segment\.analytics|appcenter|sentry|bugsnag|datadog|com\.facebook\.|appsflyer|adjust\.sdk|FirebaseAnalytics'
MAPS_SDK_ALLOWED_PATHS='^android/(app/src/main/(kotlin|java)/com/openscaffoldlabs/spokanegolf/ui/survey/[^:/]+\.kt|gradle/libs\.versions\.toml|app/build\.gradle\.kts):[0-9]+:'
maps_hits="$(grep -rInE --include='*.kt' --include='*.kts' --include='*.xml' --include='*.toml' --include='*.java' --include='*.properties' --exclude-dir=build --exclude-dir=.gradle --exclude-dir=node_modules -e "$MAPS_SDK_PATTERN" android 2>/dev/null \
  | grep -vE '\.(kts?|java):[0-9]+:[[:space:]]*(//|\*|/\*)' \
  | { grep -vE "$MAPS_SDK_ALLOWED_PATHS" || true; })"
maps_other="$(grep -rInE --include='*.kt' --include='*.kts' --include='*.xml' --include='*.toml' --include='*.java' --include='*.properties' --exclude-dir=build --exclude-dir=.gradle --exclude-dir=node_modules -e "$MAPS_SDK_PATTERN" android 2>/dev/null \
  | grep -vE '\.(kts?|java):[0-9]+:[[:space:]]*(//|\*|/\*)' \
  | grep -E "$MAPS_SDK_ALLOWED_PATHS" \
  | { grep -vE 'com\.google\.android\.gms\.(maps|common)\b|play-services-maps|com\.google\.maps\.android|maps-compose' || true; } \
  | { grep -E 'com\.google\.android\.gms|play-services' || true; })"
if [ -n "$maps_hits$maps_other" ]; then
  echo "FAIL: android: no Firebase, Crashlytics, analytics or Play services SDKs (maps SDK only for the satellite hole view)"
  printf '%s\n%s\n' "$maps_hits" "$maps_other" | sed '/^$/d' | sed 's/^/  /'
  failures=$((failures + 1))
else
  echo "ok:   android: no Firebase, Crashlytics, analytics or Play services SDKs (maps SDK only for the satellite hole view)"
fi

# The Android satellite hole view never shows the golfer's own position: no location layer and no location button.
android_maps_location="$(grep -rInE --include='*.kt' --include='*.java' --exclude-dir=build -e 'isMyLocationEnabled[[:space:]]*=[[:space:]]*true|myLocationButtonEnabled[[:space:]]*=[[:space:]]*true|setMyLocationEnabled[[:space:]]*\([[:space:]]*true|isMyLocationButtonEnabled[[:space:]]*=[[:space:]]*true|FusedLocationProvider|LocationSource' android/app/src/main/kotlin/com/openscaffoldlabs/spokanegolf/ui/survey android/app/src/main/java/com/openscaffoldlabs/spokanegolf/ui/survey 2>/dev/null \
  | grep -vE '\.(kt|java):[0-9]+:[[:space:]]*(//|\*|/\*)')"
if [ -n "$android_maps_location" ]; then
  echo "FAIL: android satellite hole view never shows the golfer's location"
  echo "$android_maps_location" | sed 's/^/  /'
  failures=$((failures + 1))
else
  echo "ok:   android satellite hole view never shows the golfer's location"
fi
android_check "android: no SQLite or Room"                           'androidx\.room|androidx\.sqlite|SQLiteOpenHelper|SQLiteDatabase|android\.database\.sqlite|sqlite3|\.sqlite\b|room-runtime|room-compiler|sqldelight'

# Android network APIs (S3-6). Raw network code may live only in android/core/src/main/kotlin/**/core/api/. Tests under
# android/core/src/test may use local fakes (com.sun.net.httpserver). To scope another family of APIs (speech, camera) the
# same way, add one more android_scoped call with its own pattern and allowed-path regex.
android_scoped() {
  local label="$1" pattern="$2" allowed="$3" hits
  hits="$(grep -rInE --include='*.kt' --include='*.kts' --include='*.java' --exclude-dir=build --exclude-dir=.gradle --exclude-dir=node_modules -e "$pattern" android 2>/dev/null \
    | grep -vE '\.(kts?|java):[0-9]+:[[:space:]]*(//|\*|/\*)' | grep -vE "$allowed")"
  if [ -n "$hits" ]; then
    echo "FAIL: $label"
    echo "$hits" | sed 's/^/  /'
    failures=$((failures + 1))
  else
    echo "ok:   $label"
  fi
}
ANDROID_NET_PATTERN='HttpURLConnection|HttpsURLConnection|java\.net\.(URL|URLConnection|Socket|ServerSocket|DatagramSocket|http)\b|(^|[^A-Za-z_.])URL\(|\.toURL\(|(^|[^A-Za-z_])(Server|Datagram|SSL)?Socket(Factory)?\(|javax\.net\.|okhttp|OkHttp|android\.net\.http|java\.net\.http|HttpClient|retrofit|ktor|io\.ktor'
ANDROID_NET_ALLOWED='^android/core/src/main/kotlin/[^:]*/core/api/[^:/]*\.kt:|^android/core/src/test/'
android_scoped "android: network APIs only in core/src/main/.../core/api (tests may use local fakes)" "$ANDROID_NET_PATTERN" "$ANDROID_NET_ALLOWED"
# Phase 2 (Dale-approved): Android speech and camera APIs stay inside their own app folders. Speech recognition and text to
# speech live only in the app voice package, CameraX and LiteRT (the pose interpreter) only in the app swing package. The core
# module, which holds no Android code, may use none of them. Gradle build files (.kts) may name the dependencies.
ANDROID_APP_PKG='^android/app/src/(main|test|androidTest)/kotlin/com/openscaffoldlabs/spokanegolf'
android_scoped "android: SpeechRecognizer, RecognizerIntent and TextToSpeech only in the app voice package" 'android\.speech\.|SpeechRecognizer|RecognizerIntent|TextToSpeech' "$ANDROID_APP_PKG/voice/|\.kts:"
android_scoped "android: androidx.camera only in the app swing package"                                'androidx\.camera' "$ANDROID_APP_PKG/swing/|\.kts:"
android_scoped "android: LiteRT and TFLite interpreter only in the app swing package"                   'com\.google\.ai\.edge\.litert|org\.tensorflow\.lite|\bInterpreter\b|litert' "$ANDROID_APP_PKG/swing/|\.kts:"

# S3-E: no HTTP or network client library may be declared in the Android version catalog or any Gradle build file
# (okhttp, ktor, retrofit, volley, apache http, fuel and the like). The app's only network code is the JDK client in core/api.
toml_hits="$(grep -rIniE --include='*.toml' --include='*.gradle' --include='*.gradle.kts' --exclude-dir=build --exclude-dir=.gradle -e 'okhttp|ktor|retrofit|volley|httpclient|http-client|fuel|apollo|grpc' android 2>/dev/null)"
if [ -n "$toml_hits" ]; then
  echo "FAIL: android: no network client library declared in gradle files or libs.versions.toml"
  echo "$toml_hits" | sed 's/^/  /'
  failures=$((failures + 1))
else
  echo "ok:   android: no network client library declared in gradle files or libs.versions.toml"
fi

# Brand names are checked everywhere in the repo (code, docs, data, CI), not only in code paths.
brand_hits="$(grep -rIniE --exclude-dir=.git --exclude-dir=.build --exclude-dir=DerivedData --exclude-dir=node_modules --exclude-dir=dist --exclude=guardrail-check.sh -e "$BRAND_PATTERN" . 2>/dev/null | drop_generated)"
reference_hits="$(grep -rIniE --exclude-dir=.git --exclude-dir=.build --exclude-dir=DerivedData --exclude-dir=node_modules --exclude-dir=dist --exclude-dir=migrations --exclude=guardrail-check.sh -e "$REFERENCE_PATTERN" . 2>/dev/null | drop_generated)"
brand_hits="$(printf '%s\n%s' "$brand_hits" "$reference_hits" | sed '/^$/d')"
if [ -n "$brand_hits" ]; then
  echo "FAIL: no third-party golf brand names"
  echo "$brand_hits" | sed 's/^/  /'
  failures=$((failures + 1))
else
  echo "ok:   no third-party golf brand names"
fi

if [ "$failures" -gt 0 ]; then
  echo "guardrail-check: $failures check(s) failed"
  exit 1
fi
echo "guardrail-check: all checks passed"
