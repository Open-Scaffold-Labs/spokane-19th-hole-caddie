#!/usr/bin/env bash
# mac-verify-v1.sh — Mac verification pass for the Spokane 19th Hole & Caddie v1 slice.
# Run from the repo root on macOS with Xcode 27.1 or newer:
#   bash scripts/mac-verify-v1.sh
# Idempotent: safe to re-run. Regenerates the git-ignored .xcodeproj and overwrites screenshots in ./screenshots-local/.
# Logs go to ./screenshots-local/logs/. Nothing is pushed, uploaded, or submitted.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT="$ROOT/screenshots-local"
LOGS="$OUT/logs"
mkdir -p "$LOGS"
SCHEME="Spokane19thHoleCaddie"
PROJECT="Spokane19thHoleCaddie.xcodeproj"
BUNDLE_ID="com.openscaffoldlabs.spokanegolf"
FAILURES=0

say()  { printf '\n== %s\n' "$*"; }
warn() { printf 'WARN: %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*"; FAILURES=$((FAILURES + 1)); }

[ "$(uname -s)" = "Darwin" ] || { echo "This script runs on macOS with Xcode. Current system: $(uname -s)."; exit 2; }

say "1. Xcode"
if ! command -v xcodebuild >/dev/null 2>&1; then echo "xcodebuild not found. Install Xcode 27.1+ and run xcode-select."; exit 2; fi
xcodebuild -version | tee "$LOGS/xcode-version.txt"
XCODE_VER="$(xcodebuild -version | awk '/^Xcode/ {print $2}')"
XCODE_MAJOR="${XCODE_VER%%.*}"
XCODE_MINOR="${XCODE_VER#*.}"; XCODE_MINOR="${XCODE_MINOR%%.*}"
if [ -n "$XCODE_MAJOR" ] && { [ "$XCODE_MAJOR" -lt 27 ] || { [ "$XCODE_MAJOR" -eq 27 ] && [ "${XCODE_MINOR:-0}" -lt 1 ]; }; }; then
  warn "Xcode 27.1 or newer is required for the iOS 27.1 SDK and iPhone Duo. Found Xcode $XCODE_VER."
fi

say "2. Available simulators"
xcrun simctl list devices available | tee "$LOGS/simulators.txt"

# Prints "runtime<TAB>UDID<TAB>name" for the available simulator matching an extended regex on its name,
# preferring the newest iOS runtime.
pick_sim() {
  local pattern="$1" runtime="" line name udid
  while IFS= read -r line; do
    case "$line" in
      "-- iOS"*) runtime="${line#-- }"; runtime="${runtime% --}" ;;
      --*) runtime="" ;;
      *)
        if [ -n "$runtime" ] && printf '%s' "$line" | grep -Eq "^[[:space:]]+${pattern}"; then
          name="$(printf '%s' "$line" | sed -E 's/^[[:space:]]+//; s/ \([0-9A-Fa-f-]{36}\).*$//')"
          udid="$(printf '%s' "$line" | sed -E 's/^.*\(([0-9A-Fa-f-]{36})\).*$/\1/')"
          printf '%s\t%s\t%s\n' "$runtime" "$udid" "$name"
        fi
        ;;
    esac
  done < <(xcrun simctl list devices available) | sort -t. -k1,1V -s | tail -n 1
}

IPHONE_ROW="$(pick_sim 'iPhone 17 Pro \(')"
[ -n "$IPHONE_ROW" ] || IPHONE_ROW="$(pick_sim 'iPhone [0-9]')"
DUO_ROW="$(pick_sim 'iPhone Duo')"
DUO_CLOSED_ROW="$(pick_sim 'iPhone Duo.*Closed')"
DUO_OPEN_ROW="$(pick_sim 'iPhone Duo.*Open')"

IPHONE_UDID="$(printf '%s' "$IPHONE_ROW" | cut -f2)"; IPHONE_NAME="$(printf '%s' "$IPHONE_ROW" | cut -f3)"
DUO_UDID="$(printf '%s' "$DUO_ROW" | cut -f2)"; DUO_NAME="$(printf '%s' "$DUO_ROW" | cut -f3)"
echo "iPhone simulator:      ${IPHONE_NAME:-none} ${IPHONE_UDID:+($IPHONE_UDID)}"
echo "iPhone Duo simulator:  ${DUO_NAME:-none} ${DUO_UDID:+($DUO_UDID)}"

say "3. Core package tests"
(cd Packages/SpokaneGolfCore && swift test) 2>&1 | tee "$LOGS/swift-test.log"
if grep -Eq "Executed [0-9]+ tests, with 0 failures" "$LOGS/swift-test.log"; then
  echo "PASS: SpokaneGolfCore tests"
else
  fail "SpokaneGolfCore swift test did not pass (see $LOGS/swift-test.log)."
fi

say "4. Generate the Xcode project"
if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is not installed. Install it with:  brew install xcodegen"
  echo "Then re-run:  bash scripts/mac-verify-v1.sh"
  exit 2
fi
xcodegen generate 2>&1 | tee "$LOGS/xcodegen.log"
[ -d "$PROJECT" ] || { echo "xcodegen did not create $PROJECT."; exit 2; }

run_tests() {
  local udid="$1" name="$2" tag="$3"
  say "xcodebuild test on $name ($udid)"
  rm -rf "$LOGS/$tag.xcresult"
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  if xcodebuild test -project "$PROJECT" -scheme "$SCHEME" -destination "platform=iOS Simulator,id=$udid" \
      -resultBundlePath "$LOGS/$tag.xcresult" -derivedDataPath "$ROOT/DerivedData" \
      CODE_SIGNING_ALLOWED=NO > "$LOGS/xcodebuild-$tag.log" 2>&1; then
    echo "PASS: tests on $name"
  else
    fail "tests on $name failed (see $LOGS/xcodebuild-$tag.log)"
  fi
  grep -E "Test Suite '.*' (passed|failed)|Executed [0-9]+ tests|error:" "$LOGS/xcodebuild-$tag.log" | tail -n 12
}

say "5. Build and test in the simulators"
if [ -n "$IPHONE_UDID" ]; then run_tests "$IPHONE_UDID" "$IPHONE_NAME" iphone; else fail "No iPhone simulator found."; fi
if [ -n "$DUO_UDID" ]; then run_tests "$DUO_UDID" "$DUO_NAME" duo; else warn "No iPhone Duo simulator found; skipping the Duo test run."; fi

say "6. Build the app for screenshots"
xcodebuild build -project "$PROJECT" -scheme "$SCHEME" -destination "generic/platform=iOS Simulator" \
  -derivedDataPath "$ROOT/DerivedData" CODE_SIGNING_ALLOWED=NO > "$LOGS/xcodebuild-build.log" 2>&1 \
  || fail "app build failed (see $LOGS/xcodebuild-build.log)"
APP="$(find "$ROOT/DerivedData/Build/Products" -maxdepth 2 -name "$SCHEME.app" -path "*iphonesimulator*" | head -n 1)"

shoot() {
  local udid="$1" file="$2"
  xcrun simctl boot "$udid" >/dev/null 2>&1 || true
  xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || true
  xcrun simctl terminate "$udid" "$BUNDLE_ID" >/dev/null 2>&1 || true
  if [ -n "$APP" ]; then
    xcrun simctl install "$udid" "$APP" >/dev/null 2>&1
    xcrun simctl launch "$udid" "$BUNDLE_ID" --uitesting-reset >/dev/null 2>&1
    sleep 3
  fi
  if xcrun simctl io "$udid" screenshot "$OUT/$file" >/dev/null 2>&1; then
    echo "saved $OUT/$file"
  else
    fail "could not capture $file on $udid"
  fi
}

say "7. Screenshots"
if [ -n "$IPHONE_UDID" ]; then shoot "$IPHONE_UDID" "phone-393x852.png"; fi
if [ -n "$DUO_UDID" ]; then
  if [ -n "$DUO_CLOSED_ROW" ] && [ -n "$DUO_OPEN_ROW" ]; then
    shoot "$(printf '%s' "$DUO_CLOSED_ROW" | cut -f2)" "duo-closed-466x678.png"
    shoot "$(printf '%s' "$DUO_OPEN_ROW" | cut -f2)" "duo-open-951x669.png"
  else
    shoot "$DUO_UDID" "duo-current-pose.png"
    cat <<EOF

iPhone Duo poses (Closed 466 x 678 pt, Open 951 x 669 pt) are switched in Xcode's Device Hub, which
simctl cannot drive. Second step, in Device Hub with this simulator:
  Simulator: $DUO_NAME
  UDID:      $DUO_UDID
  1. Set the Closed pose, then run:  xcrun simctl io $DUO_UDID screenshot screenshots-local/duo-closed-466x678.png
  2. Set the Open pose, then run:    xcrun simctl io $DUO_UDID screenshot screenshots-local/duo-open-951x669.png
The current pose was saved as screenshots-local/duo-current-pose.png.
EOF
  fi
else
  warn "No iPhone Duo simulator found; capture the Duo screenshots once a Duo runtime is installed."
fi

cat <<'EOF'

Check each screenshot:
  phone-393x852.png, duo-closed-466x678.png: single pane, course selector and The Caddie | The 19th Hole switch.
  duo-open-951x669.png: two panes, 40 pt blank gutter at x = 455..495, nothing tappable or text in x = 435..515,
  nothing hidden under the 84 pt trailing rail.
EOF

say "Result"
if [ "$FAILURES" -eq 0 ]; then echo "mac-verify-v1: all automated steps passed"; exit 0; fi
echo "mac-verify-v1: $FAILURES step(s) failed; see $LOGS"; exit 1
