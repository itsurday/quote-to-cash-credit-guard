#!/usr/bin/env bash
# Runs the checks the CI workflow runs, on this machine against the project scratch org (ADR 0009).
#   bash scripts/verify-local.sh
# Every check runs even after a failure. Full logs are in test-results/verify/.
# It does not create a scratch org unless ALLOW_CREATE=true.
set -uo pipefail

cd "$(dirname "$0")/.." || exit 2

# Only the setup step gets this: exported, it would reach npm test and change its results.
allow_create="${ALLOW_CREATE:-false}"
unset ALLOW_CREATE
LOG_DIR="test-results/verify"
# Lines worth showing even when a check passes: they say what it did and did not cover.
NOTE_PATTERN='Nothing to deploy|^(Does NOT match|Matches) [a-z.-]+json|No Apex tests yet|no critical classes|Found [0-9]+ .*violation|^Integration user access|^(ℹ|#) (tests|pass|fail) [0-9]+|^\| .*%'

rm -rf "$LOG_DIR"
mkdir -p "$LOG_DIR"

rows=()
failed=0
last_status=""

record() {
  rows+=("| $1 | $2 |")
  last_status="$2"
  [[ "$2" == "PASS" ]] || failed=1
}

# check <name> <log name> <command...>
check() {
  local name="$1" log="$LOG_DIR/$2.log"
  shift 2
  printf '\n==> %s\n' "$name"
  if "$@" >"$log" 2>&1; then
    record "$name" PASS
    grep -E "$NOTE_PATTERN" "$log" || true
  else
    record "$name" FAIL
    echo "Last lines of $log:"
    tail -n 15 "$log"
  fi
}

check "Lint" lint npm run lint
check "Format check" format npm run format:check
check "Node tests" node-tests npm test
check "Code Analyzer (severity 1-2)" code-analyzer \
  sf code-analyzer run --workspace . --target force-app --target scripts --target tests --target tools \
  --config-file code-analyzer.yml --severity-threshold 2
check "Scratch org setup and deploy" setup env ALLOW_CREATE="$allow_create" bash scripts/setup.sh
if [[ "$last_status" == "PASS" ]]; then
  check "Apex tests and coverage gate" apex bash scripts/run-apex-tests.sh
  check "Integration user access" access node scripts/check-integration-access.mjs
  # Resets the synthetic demo records first.
  check "Demo replay, twice" demo bash scripts/check-demo.sh
else
  record "Apex tests and coverage gate" SKIPPED
  record "Integration user access" SKIPPED
  record "Demo replay, twice" SKIPPED
fi

{
  echo "Commit: $(git rev-parse --short HEAD 2>/dev/null || echo unknown)"
  echo
  echo "| Check | Result |"
  echo "|---|---|"
  printf '%s\n' "${rows[@]}"
  echo
  if [[ $failed -eq 0 ]]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; fi
} | tee "$LOG_DIR/summary.md"

exit "$failed"
