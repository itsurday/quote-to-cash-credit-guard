#!/usr/bin/env bash
# Runs the Apex tests in a scratch org, then the per-class coverage gate.
#   bash scripts/run-apex-tests.sh
# ORG_ALIAS selects the org (default: quote-to-cash-credit-guard).
set -euo pipefail

cd "$(dirname "$0")/.."

ORG_ALIAS="${ORG_ALIAS:-quote-to-cash-credit-guard}"
RESULTS_DIR="test-results/apex"

# A stale report must never satisfy the gate.
rm -rf "$RESULTS_DIR"
mkdir -p "$RESULTS_DIR"

# The CLI reports an error when there is nothing to run. The gate still runs: it fails if a
# class is listed as critical and there is no report.
if grep -rqi --include='*.cls' '@isTest' force-app; then
  sf apex run test \
    --target-org "$ORG_ALIAS" \
    --test-level RunLocalTests \
    --code-coverage \
    --result-format human \
    --output-dir "$RESULTS_DIR" \
    --wait 30
else
  echo "No Apex tests yet."
fi

node scripts/check-coverage.mjs --report "$RESULTS_DIR/test-result-codecoverage.json"
