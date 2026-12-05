#!/usr/bin/env bash
# Proves that CPQ prices a quote with no person at a browser (ADR 0003):
#   ORG_ALIAS=qtc-cpq bash scripts/cpq/price-check.sh
# Creates or reuses one synthetic quote, reads it through the CPQ Quote API and has the calculator
# price it. The calculated quote is not saved. `sf` makes the requests, so no token passes through here.
#
# Settings (environment variables):
#   ORG_ALIAS        the CPQ scratch org            (required)
#   PRICE_CHECK_DIR  requests and answers are kept  (default: test-results/cpq, ignored by Git)
set -euo pipefail

cd "$(dirname "$0")/../.."

: "${ORG_ALIAS:?set ORG_ALIAS to the CPQ scratch org}"
OUT="${PRICE_CHECK_DIR:-test-results/cpq}"
# No leading slash: Git Bash would rewrite it as a Windows path.
ROUTER="services/apexrest/SBQQ/ServiceRouter"

printf '\n==> %s\n' "Checking CPQ price calculation"
mkdir -p "$OUT"

sf apex run --file scripts/apex/cpq-quote.apex --target-org "$ORG_ALIAS" >"$OUT/quote.log"
quote_id="$(grep 'USER_DEBUG' "$OUT/quote.log" | grep -oE 'CPQ_QUOTE_ID=[a-zA-Z0-9]{15,18}' | head -n 1 | cut -d= -f2 || true)"
if [[ -z "$quote_id" ]]; then
  echo "The quote was not created. See $OUT/quote.log" >&2
  exit 1
fi

sf api request rest "$ROUTER?reader=SBQQ.QuoteAPI.QuoteReader&uid=$quote_id" \
  --target-org "$ORG_ALIAS" >"$OUT/read.json"
node scripts/cpq/price-check.mjs request "$OUT/read.json" "$OUT/calculate.json"

sf api request rest "$ROUTER?loader=SBQQ.QuoteAPI.QuoteCalculator" --method PATCH \
  --header "Content-Type:application/json" --body "@$OUT/calculate.json" \
  --target-org "$ORG_ALIAS" >"$OUT/calculated.json"
node scripts/cpq/price-check.mjs verify "$OUT/calculated.json"
