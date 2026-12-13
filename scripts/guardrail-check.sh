#!/usr/bin/env bash
# Grep-based guardrail check for the Spokane 19th Hole & Caddie repo (see TEAM.md section 2).
# Run from anywhere: scripts/guardrail-check.sh
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT" || exit 2

# Forbidden third-party golf brand names, stored encoded so they never appear in a source file.
BRAND_PATTERNS_B64='MThiaXJkaWVzfGdvbGZzaG90fGFyY2Nvc3x0aGVncmludHx0aGUgZ3JpbnR8aG9sZTE5fGdvbGZsb2dpeHxnb2xmbm93fHNreWNhZGRpZXxzd2luZ3V8Z29sZnBhZHxnb2xmYnVkZHl8Z2ltbWUgZ29sZnxzaG90c2NvcGV8Z29sZiBnZW5pdXN8Z29sZm1hdGNo'
BRAND_PATTERN="$(printf '%s' "$BRAND_PATTERNS_B64" | base64 -d)"

CODE_PATHS=(Packages/SpokaneGolfCore/Sources Packages/SpokaneGolfCore/Tests Packages/SpokaneGolfCore/Package.swift App project.yml)
CODE_INCLUDES=(--include='*.swift' --include='*.yml' --include='*.plist' --include='*.entitlements')

failures=0

check_code() {
  local label="$1" pattern="$2" hits
  hits="$(grep -rInE "${CODE_INCLUDES[@]}" -e "$pattern" "${CODE_PATHS[@]}" 2>/dev/null)"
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
check_code "no URLSession"                        'URLSession'
check_code "no SQLite"                            'SQLite|sqlite3'
check_code "no gcos_app_snapshot"                 'gcos_app_snapshot'
check_code "no floating point cents fields"       '[A-Za-z_]*[Cc]ents[A-Za-z_]*[[:space:]]*:[[:space:]]*(Double|Float|CGFloat|Decimal)\b|(Double|Float|CGFloat|Decimal)\b[^\n]*[Cc]ents[[:space:]]*(=|:)'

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
