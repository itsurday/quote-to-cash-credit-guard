#!/usr/bin/env bash
# Loads the CPQ catalogue in data/cpq into a CPQ org that has the package and the project (ADR 0018):
#   ORG_ALIAS=qtc-cpq bash scripts/cpq/load-catalog.sh
# Every record is upserted on QTC_Key__c, so running it again creates nothing new.
#
# Settings (environment variables):
#   ORG_ALIAS        the CPQ scratch org            (required)
#   CATALOG_DIR      the catalogue files            (default: data/cpq)
#   CATALOG_OUT_DIR  requests and answers are kept  (default: test-results/cpq/catalog)
set -euo pipefail

cd "$(dirname "$0")/../.."

: "${ORG_ALIAS:?set ORG_ALIAS to the CPQ scratch org}"
CATALOG="${CATALOG_DIR:-data/cpq}"
OUT="${CATALOG_OUT_DIR:-test-results/cpq/catalog}"
# No leading slash: Git Bash would rewrite it as a Windows path.
UPSERT="services/data/v68.0/composite/sobjects"

step() { printf '\n==> %s\n' "$1"; }

# The key fields sit on CPQ and product objects, so only a CPQ org gets them.
step "Deploying the catalogue keys"
sf project deploy start --target-org "$ORG_ALIAS" --source-dir cpq-app --wait 30

if ! output="$(sf org assign permset --name CPQ_Catalog_Admin --target-org "$ORG_ALIAS" 2>&1)"; then
  # The CLI fails on an assignment that exists, which is what a second run finds.
  if [[ "$output" != *"Duplicate PermissionSetAssignment"* ]]; then
    echo "$output" >&2
    exit 1
  fi
fi

# assign <kind> <name>: for the user that calculates. The CLI fails on an assignment that exists.
assign_to_calculating_user() {
  local kind="$1" name="$2" output
  if ! output="$(sf org assign "$kind" --name "$name" --on-behalf-of "$calculating_user" \
    --target-org "$ORG_ALIAS" 2>&1)"; then
    if [[ "$output" != *"Duplicate PermissionSet"* ]]; then
      echo "$output" >&2
      exit 1
    fi
  fi
  echo "Assigned: $name"
}

# CPQ calculates a quote as Salesforce's platform integration user. A new org gives that user no
# access to price rules, so every calculation fails as soon as one is active (ADR 0019).
step "Letting CPQ's calculating user read the price rules"
mkdir -p "$OUT"
sf data query --target-org "$ORG_ALIAS" --json \
  --query "SELECT Username FROM User WHERE UserType = 'CloudIntegrationUser' AND IsActive = true" \
  >"$OUT/calculating-user.json"
calculating_user="$(node -e '
  const file = require("node:fs").readFileSync(process.argv[1], "utf8");
  console.log(JSON.parse(file).result.records[0]?.Username ?? "");
' "$OUT/calculating-user.json")"
if [[ -z "$calculating_user" ]]; then
  echo "The org has no active platform integration user, so CPQ could not use a price rule." >&2
  exit 1
fi
# The licence first: without it the user may not read CPQ objects at all.
assign_to_calculating_user permsetlicense SalesforceCPQ_CPQStandardPerm
assign_to_calculating_user permset CPQ_Calculation_Rules_Read

step "Loading the CPQ catalogue"
sf data query --target-org "$ORG_ALIAS" --json \
  --query "SELECT Id FROM Pricebook2 WHERE IsStandard = true" >"$OUT/pricebook.json"
pricebook_id="$(node -e '
  const file = require("node:fs").readFileSync(process.argv[1], "utf8");
  console.log(JSON.parse(file).result.records[0].Id);
' "$OUT/pricebook.json")"
# A new org has it switched off, and a quote cannot use it then.
sf data update record --sobject Pricebook2 --record-id "$pricebook_id" --values "IsActive=true" \
  --target-org "$ORG_ALIAS" >/dev/null

objects="$(node scripts/cpq/catalog.mjs steps "$CATALOG")"
for object in $objects; do
  query="$(node scripts/cpq/catalog.mjs query "$CATALOG" "$object")"
  sf data query --target-org "$ORG_ALIAS" --json --query "$query" >"$OUT/$object.existing.json"
  node scripts/cpq/catalog.mjs body "$CATALOG" "$object" \
    "$OUT/$object.existing.json" "$pricebook_id" "$OUT/$object.body.json"
  if ! sf api request rest "$UPSERT/$object/QTC_Key__c" --method PATCH \
    --header "Content-Type:application/json" --body "@$OUT/$object.body.json" \
    --target-org "$ORG_ALIAS" >"$OUT/$object.answer.json"; then
    echo "The request for $object failed. The answer:" >&2
    cat "$OUT/$object.answer.json" >&2
    exit 1
  fi
  node scripts/cpq/catalog.mjs report "$CATALOG" "$object" "$OUT/$object.answer.json"
done
