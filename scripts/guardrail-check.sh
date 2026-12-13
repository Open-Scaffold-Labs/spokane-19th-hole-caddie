#!/usr/bin/env bash
# Grep-based guardrail check for the Spokane 19th Hole & Caddie repo (see TEAM.md section 2).
# Run from anywhere: scripts/guardrail-check.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# Forbidden third-party golf brand names (GPS/scoring apps, swing-analysis and launch-monitor brands, spaced and
# unspaced variants), stored encoded so they never appear in a source file.
BRAND_PATTERNS_B64='MTggP2JpcmRpZXN8Z29sZnNob3R8YXJjY29zfHRoZSA/Z3JpbnR8aG9sZTE5fGdvbGYgP2xvZ2l4fGdvbGZub3d8c2t5ID9jYWRkaWV8c3dpbmd1fGdvbGZbIC1dP3BhZHxnb2xmWyAtXT9idWRkeXxnaW1tZSBnb2xmfHNob3RbIC1dP3Njb3BlfGdvbGYgZ2VuaXVzfGdvbGZtYXRjaHxnb2xmWyAtXT9raXR8Z3Jhc3N5fHRyYWNrID9tYW58ZmxpZ2h0ID9zY29wZXxyYXBzb2RvfHNreSA/dHJha3xzcG9ydHNib3h8aHVkbCB0ZWNobmlxdWV8Z29sZiA/dGVjfGZvcmVzaWdodCBzcG9ydHN8XGJtZXZvXGJ8Z2FybWluIGFwcHJvYWNofGFpIGdvbGYgY2FkZGll'
BRAND_PATTERN="$(printf '%s' "$BRAND_PATTERNS_B64" | base64 -d)"

CODE_PATHS=(Packages/SpokaneGolfCore/Sources Packages/SpokaneGolfCore/Tests Packages/SpokaneGolfCore/Package.swift App project.yml db scripts)
CODE_INCLUDES=(--include='*.swift' --include='*.yml' --include='*.plist' --include='*.entitlements' --include='*.sql' --include='*.sh' --include='*.py')
# This script names the patterns it looks for, so it never scans itself.
CODE_EXCLUDES=(--exclude=guardrail-check.sh)
# App code only (no network APIs at all); scripts/ legitimately fetch public data at build time, outside the app.
APP_PATHS=(Packages/SpokaneGolfCore/Sources App project.yml)

failures=0

check_code() {
  local label="$1" pattern="$2" hits
  # Comment-only lines in SQL and shell/Python (for example "-- no SQLite blobs") document a rule; they do not break it.
  hits="$(grep -rInE "${CODE_INCLUDES[@]}" "${CODE_EXCLUDES[@]}" -e "$pattern" "${CODE_PATHS[@]}" 2>/dev/null \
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
check_code "no CoreLocation / CLLocation"         'CoreLocation|CLLocation'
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
check_code "no URLSession"                        'URLSession'
check_app  "no network APIs in app code"          'import[[:space:]]+Network\b|URLRequest|WKWebView|import[[:space:]]+WebKit|openURL|(^|[^A-Za-z_])Link\(|NWConnection|URLSessionWebSocketTask'
# SQL and docs may say "no SQLite"; only real use (a .sqlite file, sqlite3 calls, import SQLite) fails.
check_code "no SQLite"                            'import[[:space:]]+SQLite|sqlite3|\.sqlite\b|SQLite\.swift'
check_code "no gcos_app_snapshot"                 'gcos_app_snapshot'
check_code "no floating point cents fields"       '[A-Za-z_]*[Cc]ents[A-Za-z_]*[[:space:]]*:[[:space:]]*(Double|Float|CGFloat|Decimal)\b|(Double|Float|CGFloat|Decimal)\b[^\n]*[Cc]ents[[:space:]]*(=|:)'

# Brand names are checked everywhere in the repo (code, docs, data, CI), not only in code paths.
brand_hits="$(grep -rIniE --exclude-dir=.git --exclude-dir=.build --exclude-dir=DerivedData --exclude=guardrail-check.sh -e "$BRAND_PATTERN" . 2>/dev/null)"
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
