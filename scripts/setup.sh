#!/usr/bin/env bash
# One command from a clean clone to a working scratch org:
#   bash scripts/setup.sh
# Reuses the org if the alias still answers, so a project never holds more than one.
#
# Settings (environment variables):
#   ORG_ALIAS      scratch org alias          (default: quote-to-cash-credit-guard)
#   DEV_HUB        Dev Hub alias              (default: dev-hub)
#   DURATION_DAYS  life of a new scratch org  (default: 7)
#   SET_DEFAULT    make it the default org    (default: true)
#   ALLOW_CREATE   false: only reuse an org   (default: true)
set -euo pipefail

cd "$(dirname "$0")/.."

ORG_ALIAS="${ORG_ALIAS:-quote-to-cash-credit-guard}"
DEV_HUB="${DEV_HUB:-dev-hub}"
DURATION_DAYS="${DURATION_DAYS:-7}"
SET_DEFAULT="${SET_DEFAULT:-true}"
ALLOW_CREATE="${ALLOW_CREATE:-true}"
MIN_REMAINING=3

# Later tickets add their permission sets here.
PERMISSION_SETS=()

step() { printf '\n==> %s\n' "$1"; }

org_answers() {
  sf data query --target-org "$ORG_ALIAS" --query "SELECT Id FROM Organization" >/dev/null 2>&1
}

alias_is_taken() {
  sf alias list --json | node -e '
    const input = require("node:fs").readFileSync(0, "utf8");
    const taken = JSON.parse(input).result.some((entry) => entry.alias === process.argv[1]);
    process.exit(taken ? 0 : 1);
  ' "$ORG_ALIAS"
}

# A known alias that does not answer may be a network fault. Creating a new org then would take
# the alias away from a live one, so a person decides.
stop_on_silent_org() {
  cat >&2 <<EOF
Org '$ORG_ALIAS' is known but does not answer. Not creating another one.
Check your connection and run again. If the org expired or is broken, remove it first:
  sf org delete scratch --target-org $ORG_ALIAS --no-prompt
  sf alias unset $ORG_ALIAS
EOF
  exit 1
}

check_dev_hub_limits() {
  sf org list limits --target-org "$DEV_HUB" --json | node -e '
    const input = require("node:fs").readFileSync(0, "utf8");
    const minimum = Number(process.argv[1]);
    const limits = JSON.parse(input).result;
    for (const name of ["ActiveScratchOrgs", "DailyScratchOrgs"]) {
      const limit = limits.find((entry) => entry.name === name);
      if (!limit) throw new Error(`Dev Hub did not report ${name}`);
      console.log(`${name}: ${limit.remaining} of ${limit.max} remaining`);
      if (limit.remaining < minimum) {
        console.error(`Fewer than ${minimum} ${name} remaining. Not creating an org.`);
        process.exit(1);
      }
    }
  ' "$MIN_REMAINING"
}

create_org() {
  if [[ "$ALLOW_CREATE" != "true" ]]; then
    echo "Org '$ORG_ALIAS' not found, and ALLOW_CREATE=$ALLOW_CREATE. Not creating one." >&2
    exit 1
  fi

  step "Checking Dev Hub limits"
  check_dev_hub_limits

  step "Creating scratch org '$ORG_ALIAS'"
  local flags=()
  if [[ "$SET_DEFAULT" == "true" ]]; then
    flags+=(--set-default)
  fi
  sf org create scratch \
    --target-dev-hub "$DEV_HUB" \
    --definition-file config/project-scratch-def.json \
    --alias "$ORG_ALIAS" \
    --duration-days "$DURATION_DAYS" \
    --wait 15 \
    ${flags[@]+"${flags[@]}"}
}

deploy_source() {
  step "Deploying source"
  if [[ -z "$(find force-app -type f ! -name .gitkeep -print -quit)" ]]; then
    echo "force-app holds no metadata yet. Nothing to deploy."
    return
  fi
  sf project deploy start --target-org "$ORG_ALIAS" --source-dir force-app --wait 30
}

assign_permission_sets() {
  step "Assigning permission sets"
  if [[ ${#PERMISSION_SETS[@]} -eq 0 ]]; then
    echo "None defined yet."
    return
  fi
  local name
  for name in "${PERMISSION_SETS[@]}"; do
    sf org assign permset --name "$name" --target-org "$ORG_ALIAS"
  done
}

load_data() {
  step "Loading seed data"
  if [[ ! -f data/plan.json ]]; then
    echo "No data/plan.json yet."
    return
  fi
  sf data import tree --plan data/plan.json --target-org "$ORG_ALIAS"
}

if org_answers; then
  step "Reusing scratch org '$ORG_ALIAS'"
elif alias_is_taken; then
  stop_on_silent_org
else
  create_org
fi
deploy_source
assign_permission_sets
load_data
step "Done. Open the org with: sf org open --target-org $ORG_ALIAS"
