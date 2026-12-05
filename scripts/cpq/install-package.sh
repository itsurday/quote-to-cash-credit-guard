#!/usr/bin/env bash
# Installs the CPQ package in the org ORG_ALIAS and gives the user access to it. Safe to run again.
# scripts/setup.sh runs it for scripts/setup-cpq.sh. Commands and package version: ADR 0003.
set -euo pipefail

: "${ORG_ALIAS:?set ORG_ALIAS to the CPQ scratch org}"
# Salesforce CPQ Summer '26, 262.4
PACKAGE_ID=04tal000007EVZNAA4

package_is_installed() {
  sf package installed list --target-org "$ORG_ALIAS" --json | node -e '
    const input = require("node:fs").readFileSync(0, "utf8");
    const found = JSON.parse(input).result.some((entry) => entry.SubscriberPackageNamespace === "SBQQ");
    process.exit(found ? 0 : 1);
  '
}

# assign <kind> <flags...>: the CLI fails on an assignment that exists, which a second run finds.
assign() {
  local kind="$1" output
  shift
  if ! output="$(sf org assign "$kind" "$@" --target-org "$ORG_ALIAS" 2>&1)"; then
    if [[ "$output" != *"Duplicate PermissionSet"* ]]; then
      echo "$output" >&2
      exit 1
    fi
  fi
  echo "Assigned: $2"
}

if package_is_installed; then
  echo "The CPQ package is already installed."
else
  printf '\n==> %s\n' "Installing the CPQ package (about 5 minutes)"
  sf package install --package "$PACKAGE_ID" --target-org "$ORG_ALIAS" \
    --security-type AllUsers --wait 9 --publish-wait 5 --no-prompt
  # An install that outlasts --wait ends without an error.
  if ! package_is_installed; then
    echo "The CPQ package is not installed yet. Run this script again in a few minutes." >&2
    exit 1
  fi
fi

printf '\n==> %s\n' "Assigning CPQ access"
assign permsetlicense --name SalesforceCPQ_CPQStandardPerm
assign permset --name SBQQ__SteelBrickCPQPSLAccess
assign permset --name SBQQ__SteelBrickCPQAdmin
