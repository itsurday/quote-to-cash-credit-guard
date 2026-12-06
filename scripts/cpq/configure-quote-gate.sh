#!/usr/bin/env bash
# The Finance credit gate on a CPQ quote, in the CPQ org (ADR 0021):
#   ORG_ALIAS=qtc-cpq bash scripts/cpq/configure-quote-gate.sh
# Deploys the fields, workflow and validation rule in cpq-app, gives the running user the read-only
# permission set, then names the Finance approvers and deploys the approval process. This is the
# CPQ counterpart of configure_approval_process in scripts/setup.sh. Safe to run again, and run it
# again after Finance_Approver is granted or removed.
set -euo pipefail

cd "$(dirname "$0")/../.."

: "${ORG_ALIAS:?set ORG_ALIAS to the CPQ scratch org}"

step() { printf '\n==> %s\n' "$1"; }

step "Deploying the CPQ quote gate fields and rule"
sf project deploy start --target-org "$ORG_ALIAS" --source-dir cpq-app --wait 30

if ! output="$(sf org assign permset --name CPQ_Quote_Credit_Read --target-org "$ORG_ALIAS" 2>&1)"; then
  # The CLI fails on an assignment that exists, which a second run finds.
  if [[ "$output" != *"Duplicate PermissionSetAssignment"* ]]; then
    echo "$output" >&2
    exit 1
  fi
fi

step "Naming the Finance approvers of the CPQ quote"
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
sf data query --target-org "$ORG_ALIAS" --json --query \
  "SELECT Assignee.Username FROM PermissionSetAssignment WHERE PermissionSet.Name = 'Finance_Approver' AND Assignee.IsActive = true ORDER BY Assignee.Username" \
  >"$WORK_DIR/approvers.json"
node scripts/approval-process.mjs "$WORK_DIR/approvers.json" "$WORK_DIR/approval" config/approval-process-cpq
sf project deploy start --target-org "$ORG_ALIAS" --metadata-dir "$WORK_DIR/approval" --wait 30
