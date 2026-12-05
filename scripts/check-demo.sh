#!/usr/bin/env bash
# Replays the demo into the scratch org from a clean state, then again: both runs must match
# fixtures/demo.expected.json. The first proves the ledger, the second that a retry changes nothing.
#   bash scripts/check-demo.sh
# It first deletes what earlier replays created (synthetic records only). Run scripts/setup.sh first.
set -euo pipefail

cd "$(dirname "$0")/.."

ORG_ALIAS="${ORG_ALIAS:-quote-to-cash-credit-guard}"

sf apex run --file scripts/apex/reset-demo.apex --target-org "$ORG_ALIAS" >/dev/null

for run in first second; do
  printf '\n==> Demo replay, %s run\n' "$run"
  node tools/replay/cli.mjs fixtures/demo.json
done
