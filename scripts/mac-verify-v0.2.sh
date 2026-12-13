#!/usr/bin/env bash
# mac-verify-v0.2.sh — Mac verification pass for Spokane 19th Hole & Caddie v0.2.0 (build 2).
# Run from the repo root on macOS:
#   bash scripts/mac-verify-v0.2.sh
# Needs an Xcode with the iOS 27.1+ SDK. If the selected Xcode is older, the script picks the newest
# /Applications/Xcode*.app that has iOS 27.1+ (or honor DEVELOPER_DIR if you set it yourself).
# Idempotent: safe to re-run. Regenerates the git-ignored .xcodeproj, reuses or creates one iPhone 16 simulator
# (393 x 852 pt) on an iOS 27.1+ runtime, and overwrites ./screenshots-local/ plus docs/screenshots/v0.2/. Nothing is pushed
# or uploaded. The flow UI test attaches onboarding, home, play-voice-caddie, nineteenth-hole, nineteenth-hole-gross (game blocks labelled Gross), my-bag, my-bag-bottom, profile and profile-bottom screenshots;
# this script exports them as docs/screenshots/v0.2/iphone16-<name>.png and duo-closed-<name>.png.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="$ROOT/screenshots-local"
LOGS="$OUT/logs"
mkdir -p "$LOGS"
SCHEME="Spokane19thHoleCaddie"
PROJECT="Spokane19thHoleCaddie.xcodeproj"
BUNDLE_ID="com.openscaffoldlabs.spokanegolf"
MIN_IOS="27.1"
PHONE_SIM_NAME="iPhone 16 (Spokane 393x852)"
FAILURES=0
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

say()  { printf '\n== %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILURES=$((FAILURES + 1)); }
# version_ge A B: true when version A >= version B (major.minor).
version_ge() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n 1)" = "$2" ]; }

[ "$(uname -s)" = "Darwin" ] || { echo "This script runs on macOS with Xcode. Current system: $(uname -s)."; exit 2; }

say "1. Xcode"
command -v xcodebuild >/dev/null 2>&1 || { echo "xcodebuild not found. Install Xcode 27.1+."; exit 2; }
sdk_version() { xcodebuild -showsdks 2>/dev/null | sed -nE 's/.*-sdk iphonesimulator([0-9.]+).*/\1/p' | sort -V | tail -n 1; }
SDK="$(sdk_version)"
if [ -z "${DEVELOPER_DIR:-}" ] && ! version_ge "${SDK:-0}" "$MIN_IOS"; then
  for app in $(ls -d /Applications/Xcode*.app 2>/dev/null | sort -r); do
    cand="$(DEVELOPER_DIR="$app/Contents/Developer" sdk_version)"
    if version_ge "${cand:-0}" "$MIN_IOS" && { [ -z "${BEST_SDK:-}" ] || version_ge "$cand" "$BEST_SDK"; }; then
      BEST_APP="$app"; BEST_SDK="$cand"
    fi
  done
  if [ -n "${BEST_APP:-}" ]; then
    export DEVELOPER_DIR="$BEST_APP/Contents/Developer"
    echo "Selected Xcode lacks the iOS $MIN_IOS SDK; using $BEST_APP for this run only (xcode-select unchanged)."
    SDK="$(sdk_version)"
  fi
fi
xcodebuild -version | tee "$LOGS/xcode-version.txt"
echo "iOS Simulator SDK: ${SDK:-none}" | tee -a "$LOGS/xcode-version.txt"
version_ge "${SDK:-0}" "$MIN_IOS" || { echo "No Xcode with the iOS $MIN_IOS+ SDK was found. Install Xcode 27.1 or newer."; exit 2; }

say "2. Available simulators"
xcrun simctl list devices available | tee "$LOGS/simulators.txt"

# Prints "runtime<TAB>UDID<TAB>name" for the available simulator whose name matches an extended regex,
# on the newest iOS runtime that is at least MIN_IOS.
pick_sim() {
  local pattern="$1" runtime="" ver="" line name udid
  while IFS= read -r line; do
    case "$line" in
      "-- iOS "*) runtime="${line#-- }"; runtime="${runtime% --}"; ver="${runtime#iOS }" ;;
      --*) runtime=""; ver="" ;;
      *)
        if [ -n "$runtime" ] && version_ge "$ver" "$MIN_IOS" && printf '%s' "$line" | grep -Eq "^[[:space:]]+${pattern}"; then
          name="$(printf '%s' "$line" | sed -E 's/^[[:space:]]+//; s/ \([0-9A-Fa-f-]{36}\).*$//')"
          udid="$(printf '%s' "$line" | sed -E 's/^.*\(([0-9A-Fa-f-]{36})\).*$/\1/')"
          printf '%s\t%s\t%s\n' "$ver" "$udid" "$name"
        fi
        ;;
    esac
  done < <(xcrun simctl list devices available) | sort -t. -k1,1n -k2,2n -s | tail -n 1
}

newest_runtime_id() {
  xcrun simctl list runtimes available | sed -nE 's/^iOS ([0-9.]+) .* - (com\.apple\.CoreSimulator\.SimRuntime\.iOS-[0-9-]+)$/\1 \2/p' \
    | while read -r v id; do version_ge "$v" "$MIN_IOS" && echo "$v $id"; done | sort -V | tail -n 1 | cut -d' ' -f2
}

# 393 x 852 pt phone: reuse our iPhone 16 simulator, create it once if missing.
IPHONE_ROW="$(pick_sim 'iPhone 16 \(Spokane 393x852\)')"
[ -n "$IPHONE_ROW" ] || IPHONE_ROW="$(pick_sim 'iPhone 16 \(')"
if [ -z "$IPHONE_ROW" ]; then
  RT="$(newest_runtime_id)"
  if [ -n "$RT" ] && xcrun simctl create "$PHONE_SIM_NAME" com.apple.CoreSimulator.SimDeviceType.iPhone-16 "$RT" >/dev/null 2>&1; then
    echo "Created simulator '$PHONE_SIM_NAME' on $RT"
    IPHONE_ROW="$(pick_sim 'iPhone 16 \(Spokane 393x852\)')"
  fi
fi
[ -n "$IPHONE_ROW" ] || IPHONE_ROW="$(pick_sim 'iPhone [0-9]+ \(')"
DUO_ROW="$(pick_sim 'iPhone Duo \(')"

IPHONE_UDID="$(printf '%s' "$IPHONE_ROW" | cut -f2)"; IPHONE_NAME="$(printf '%s' "$IPHONE_ROW" | cut -f3)"
DUO_UDID="$(printf '%s' "$DUO_ROW" | cut -f2)"; DUO_NAME="$(printf '%s' "$DUO_ROW" | cut -f3)"
echo "iPhone simulator:      ${IPHONE_NAME:-none} ${IPHONE_UDID:+($IPHONE_UDID, iOS $(printf '%s' "$IPHONE_ROW" | cut -f1))}"
echo "iPhone Duo simulator:  ${DUO_NAME:-none} ${DUO_UDID:+($DUO_UDID, iOS $(printf '%s' "$DUO_ROW" | cut -f1))}"

say "3. Core package tests"
(cd Packages/SpokaneGolfCore && swift test) > "$LOGS/swift-test.log" 2>&1
grep -E "Executed [0-9]+ tests" "$LOGS/swift-test.log" | tail -n 1
if grep -Eq "Executed [0-9]+ tests, with 0 failures" "$LOGS/swift-test.log"; then
  echo "PASS: SpokaneGolfCore tests"
else
  fail "SpokaneGolfCore swift test did not pass (see $LOGS/swift-test.log)."
fi

say "4. Generate the Xcode project"
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is not installed. Install it with:  brew install xcodegen"
  echo "Then re-run:  bash scripts/mac-verify-v0.2.sh"
  exit 2
fi
xcodegen generate 2>&1 | tee "$LOGS/xcodegen.log"
[ -d "$PROJECT" ] || { echo "xcodegen did not create $PROJECT."; exit 2; }

run_tests() {
  local udid="$1" name="$2" tag="$3"
  say "xcodebuild test on $name ($udid)"
  rm -rf "$LOGS/$tag.xcresult"
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || true
  if xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -destination "platform=iOS Simulator,id=$udid" \
      -resultBundlePath "$LOGS/$tag.xcresult" -derivedDataPath "$ROOT/DerivedData" \
      CODE_SIGNING_ALLOWED=NO > "$LOGS/xcodebuild-$tag.log" 2>&1; then
    echo "PASS: tests on $name"
  else
    fail "tests on $name failed (see $LOGS/xcodebuild-$tag.log)"
  fi
  grep -E "Test Case .*(failed|skipped)|Executed [0-9]+ tests|error:|\*\* TEST" "$LOGS/xcodebuild-$tag.log" | sort -u | tail -n 14
}

say "5. Build and test in the simulators"
if [ -n "$IPHONE_UDID" ]; then run_tests "$IPHONE_UDID" "$IPHONE_NAME" iphone; else fail "No iPhone simulator on iOS $MIN_IOS+ found."; fi
if [ -n "$DUO_UDID" ]; then run_tests "$DUO_UDID" "$DUO_NAME" duo; else warn "No iPhone Duo simulator found; skipping the Duo test run."; fi

# The flow UI test attaches one screenshot per screen. Export them into docs/screenshots/v0.2 with a device prefix.
SHOTS="$ROOT/docs/screenshots/v0.2"
mkdir -p "$SHOTS"
FLOW_NAMES="onboarding home home-bottom play-voice-caddie play-bottom nineteenth-hole nineteenth-hole-bottom nineteenth-hole-gross my-bag my-bag-bottom profile profile-bottom"
# export_flow_shots XCRESULT PREFIX
export_flow_shots() {
  local xcresult="$1" prefix="$2" dir name file
  [ -d "$xcresult" ] || { warn "no $xcresult to export screenshots from"; return; }
  dir="$LOGS/attachments-$prefix"
  rm -rf "$dir" && mkdir -p "$dir"
  if ! xcrun xcresulttool export attachments --path "$xcresult" --output-path "$dir" >/dev/null 2>&1; then
    warn "could not export attachments from $xcresult"; return
  fi
  for name in $FLOW_NAMES; do
    file="$(/usr/bin/python3 -c 'import json,sys
for t in json.load(open(sys.argv[1])):
    for a in t["attachments"]:
        if a["suggestedHumanReadableName"].startswith(sys.argv[2] + "_"):
            print(a["exportedFileName"]); sys.exit()' "$dir/manifest.json" "$name" 2>/dev/null)"
    if [ -n "$file" ]; then
      cp "$dir/$file" "$SHOTS/$prefix-$name.png"
      echo "saved docs/screenshots/v0.2/$prefix-$name.png"
    else
      fail "no '$name' screenshot attachment in $xcresult (did the flow test run?)"
    fi
  done
}
export_flow_shots "$LOGS/iphone.xcresult" iphone16
export_flow_shots "$LOGS/duo.xcresult" duo-closed

# The two-pane layout picture comes from the iPhone landscape fold-band test (852 pt wide). XCUIScreen captures the raw
# portrait framebuffer, so turn it upright.
if [ -f "$LOGS/attachments-iphone16/manifest.json" ]; then
  PANE="$(/usr/bin/python3 -c 'import json,sys
for t in json.load(open(sys.argv[1])):
    for a in t["attachments"]:
        if a["suggestedHumanReadableName"].startswith("two-pane-landscape"):
            print(a["exportedFileName"]); sys.exit()' "$LOGS/attachments-iphone16/manifest.json" 2>/dev/null)"
  if [ -n "$PANE" ]; then
    cp "$LOGS/attachments-iphone16/$PANE" "$OUT/phone-landscape-two-pane-852x393.png"
    W="$(sips -g pixelWidth "$OUT/phone-landscape-two-pane-852x393.png" | awk '/pixelWidth/ {print $2}')"
    H="$(sips -g pixelHeight "$OUT/phone-landscape-two-pane-852x393.png" | awk '/pixelHeight/ {print $2}')"
    if [ "$W" -lt "$H" ]; then sips -r 270 "$OUT/phone-landscape-two-pane-852x393.png" >/dev/null; fi
    echo "saved $OUT/phone-landscape-two-pane-852x393.png"
  fi
fi

say "6. Build the app for screenshots"
xcodebuild build -project "$PROJECT" -scheme "$SCHEME" -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$ROOT/DerivedData" CODE_SIGNING_ALLOWED=NO > "$LOGS/xcodebuild-build.log" 2>&1 \
  || fail "app build failed (see $LOGS/xcodebuild-build.log)"
APP="$(find "$ROOT/DerivedData/Build/Products" -maxdepth 2 -name "$SCHEME.app" -path "*iphonesimulator*" | head -n 1)"

# launch_fresh UDID [extra launch arguments...]  (for example --launch-swing-coach)
launch_fresh() {
  local udid="$1"; shift
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || true
  xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  [ -n "$APP" ] && xcrun simctl install "$udid" "$APP" >/dev/null 2>&1
  xcrun simctl launch "$udid" "$BUNDLE_ID" -uiTestReset -uiTestSkipOnboarding "$@" >/dev/null 2>&1
  sleep 4
}

shoot() {
  local udid="$1" file="$2"; shift 2
  if xcrun simctl io "$udid" screenshot "$@" "$OUT/$file" >/dev/null 2>&1; then
    echo "saved $OUT/$file"
  else
    fail "could not capture $file on $udid"
  fi
}

say "7. Screenshots"
if [ -n "$IPHONE_UDID" ]; then
  launch_fresh "$IPHONE_UDID"; shoot "$IPHONE_UDID" "phone-393x852.png"
  launch_fresh "$IPHONE_UDID" --launch-swing-coach; shoot "$IPHONE_UDID" "swing-coach-phone-393x852.png"
fi
if [ -n "$DUO_UDID" ]; then
  launch_fresh "$DUO_UDID"
  # The Duo simulator has two screens: "primary" is the outer 466 x 678 pt display (closed) and "primary-1" the
  # inner 951 x 669 pt display (open). simctl cannot change the pose, so the open screen is captured only when it
  # is lit; switch the pose to Open in Device Hub first, then re-run this script or the command printed below.
  shoot "$DUO_UDID" "duo-closed-466x678.png" --display=primary
  shoot "$DUO_UDID" "duo-open-951x669.png" --display=primary-1
  # An unlit screen is pure black: shrink it to a small BMP and look at the brightest byte.
  sips -s format bmp -Z 32 "$OUT/duo-open-951x669.png" --out "$LOGS/duo-open-thumb.bmp" >/dev/null 2>&1
  BRIGHTEST="$(od -An -tu1 -j 54 "$LOGS/duo-open-thumb.bmp" 2>/dev/null | tr -s ' ' '\n' | sed '/^$/d' | sort -n | tail -n 1)"
  if [ "${BRIGHTEST:-0}" -lt 16 ]; then
    rm -f "$OUT/duo-open-951x669.png"
    warn "The Duo's inner (open) screen is dark: the simulator is in the Closed pose."
    cat <<EOF
  Second step (Device Hub, about 30 seconds):
    1. Open /Applications/<your Xcode>/Contents/Applications/DeviceHub.app and select "$DUO_NAME" ($DUO_UDID).
    2. Set the pose to Open, then run:
       xcrun simctl io $DUO_UDID screenshot --display=primary-1 screenshots-local/duo-open-951x669.png
EOF
  fi
else
  warn "No iPhone Duo simulator found; capture the Duo screenshots once a Duo runtime is installed."
fi

cat <<'EOF'

Check each screenshot:
  docs/screenshots/v0.2/iphone16-*.png and duo-closed-*.png: onboarding, home, play-voice-caddie (the confirmation chip with
  Log / Edit / Undo), nineteenth-hole, nineteenth-hole-gross (game blocks labelled Gross), my-bag, my-bag-bottom, profile, profile-bottom (scrolled to the end: the last row
  must clear the floating tab bar). Yardage Book look, no emoji, no frosted glass.
  phone-393x852.png, duo-closed-466x678.png: Home in a single pane with the bottom tab bar.
  swing-coach-phone-393x852.png: Swing Coach with sample label, keyframes, privacy badge.
  phone-landscape-two-pane-852x393.png, duo-open-951x669.png: two panes (sidebar left, section right), blank gutter on the
  window center, nothing tappable or text within 40 pt either side of the center (x = 435..515 on the 951 pt Duo).
EOF

say "Result"
if [ "$FAILURES" -eq 0 ]; then echo "mac-verify-v0.2: all automated steps passed"; exit 0; fi
echo "mac-verify-v0.2: $FAILURES step(s) failed; see $LOGS"; exit 1
