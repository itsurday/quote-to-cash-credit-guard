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
#   SECRETS_DIR    key and connection details (default: .secrets, ignored by Git)
#   SHARING_PAUSE_SECONDS  wait before deploying again while sharing is recalculated (default: 30)
#   SCRATCH_DEF    definition of a new org    (default: config/project-scratch-def.json)
#   AFTER_ORG_SCRIPT  script to run, with ORG_ALIAS, once the org exists and before the deploy
set -euo pipefail

cd "$(dirname "$0")/.."

ORG_ALIAS="${ORG_ALIAS:-quote-to-cash-credit-guard}"
DEV_HUB="${DEV_HUB:-dev-hub}"
DURATION_DAYS="${DURATION_DAYS:-7}"
SET_DEFAULT="${SET_DEFAULT:-true}"
ALLOW_CREATE="${ALLOW_CREATE:-true}"
SECRETS_DIR="${SECRETS_DIR:-.secrets}"
SCRATCH_DEF="${SCRATCH_DEF:-config/project-scratch-def.json}"
AFTER_ORG_SCRIPT="${AFTER_ORG_SCRIPT:-}"
MIN_REMAINING=3
SHARING_PAUSE_SECONDS="${SHARING_PAUSE_SECONDS:-30}"
SHARING_ATTEMPTS=10

# Assigned to the user who runs this script. A new org has no other person to approve quotes or to
# work collections cases, so this user also plays Finance and the collections agent. The integration
# user gets its own set below; the other persona sets are for the people who play those roles.
PERMISSION_SETS=(AR_Admin Finance_Approver Collections_Agent)

# The assignment rule names the Collections queue, and the platform refuses it while the queue is
# new in the same deployment. These folders are the queue and what it needs.
QUEUE_FOLDERS=(groups serviceChannels queueRoutingConfigs queues)

KEY_FILE="$SECRETS_DIR/ar-integration.key"
CERT_FILE="$SECRETS_DIR/ar-integration.crt"
CONNECTION_FILE="$SECRETS_DIR/ar-integration.connection.json"
WORK_DIR=""
trap '[[ -z "$WORK_DIR" ]] || rm -rf "$WORK_DIR"' EXIT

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
    --definition-file "$SCRATCH_DEF" \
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
  local folder queue_flags=()
  for folder in "${QUEUE_FOLDERS[@]}"; do
    queue_flags+=(--source-dir "force-app/main/default/$folder")
  done
  sf project deploy start --target-org "$ORG_ALIAS" "${queue_flags[@]}" --wait 30

  # Every other folder, then the sharing rules. The SLA process is left out once the org has it.
  local skip_sla=false source_flags=()
  if sla_process_exists; then
    echo "The Collections SLA process is already in the org: it is not redeployed (ADR 0015)."
    skip_sla=true
  fi
  for folder in force-app/main/default/*/; do
    folder="${folder%/}"
    [[ "$folder" == */sharingRules ]] && continue
    [[ "$skip_sla" == "true" && "$folder" == */entitlementProcesses ]] && continue
    source_flags+=(--source-dir "$folder")
  done
  sf project deploy start --target-org "$ORG_ALIAS" "${source_flags[@]}" --wait 30
  deploy_when_sharing_is_free --source-dir force-app/main/default/sharingRules
}

# The deployment that makes accounts private starts a sharing recalculation, and the platform refuses
# a sharing rule until it has finished. So the rules are deployed last and on their own: a failed
# deployment that also held the private defaults would roll them back and start over. Every other
# failure stops the script at once.
deploy_when_sharing_is_free() {
  local attempt output
  for ((attempt = 1; attempt <= SHARING_ATTEMPTS; attempt++)); do
    if output="$(sf project deploy start --target-org "$ORG_ALIAS" "$@" --wait 30 2>&1)"; then
      echo "$output"
      return 0
    fi
    if [[ "$output" != *"sharing operation already in progress"* ]] || ((attempt == SHARING_ATTEMPTS)); then
      break
    fi
    echo "The org is still recalculating sharing. Deploying again in ${SHARING_PAUSE_SECONDS}s."
    sleep "$SHARING_PAUSE_SECONDS"
  done
  echo "$output"
  return 1
}

# Once a case or an entitlement has used a process, even a deleted one, the platform refuses to
# update it.
sla_process_exists() {
  sf data query --target-org "$ORG_ALIAS" --json --query \
    "SELECT Id FROM SlaProcess WHERE Name = 'Collections SLA'" |
    node -e '
    const input = require("node:fs").readFileSync(0, "utf8");
    process.exit(JSON.parse(input).result.records.length > 0 ? 0 : 1);
  '
}

assign_permission_sets() {
  step "Assigning permission sets"
  local name output
  for name in "${PERMISSION_SETS[@]}"; do
    if output="$(sf org assign permset --name "$name" --target-org "$ORG_ALIAS" 2>&1)"; then
      echo "Assigned $name"
    # The CLI fails on an assignment that exists, which is what a second run finds.
    elif [[ "$output" == *"Duplicate PermissionSetAssignment"* ]]; then
      echo "$name is already assigned"
    else
      echo "$output" >&2
      exit 1
    fi
  done
}

create_integration_user() {
  step "Creating the integration user"
  sf apex run --file scripts/apex/integration-user.apex --target-org "$ORG_ALIAS" >/dev/null
}

# The group membership gives the queue and the account access. Permission sets are assigned above.
join_collections_team() {
  step "Making you a collections agent"
  sf apex run --file scripts/apex/collections-agent.apex --target-org "$ORG_ALIAS" >/dev/null
}

# A Knowledge User licence lets the user read articles. The three how-to articles for collections
# agents are created and published once: a second run finds them by URL name and leaves them.
load_knowledge_articles() {
  step "Publishing the collections how-to articles"
  sf apex run --file scripts/apex/knowledge-user.apex --target-org "$ORG_ALIAS" >/dev/null
  sf apex run --file scripts/apex/knowledge-articles.apex --target-org "$ORG_ALIAS" >/dev/null
}

make_work_dir() {
  WORK_DIR="$(mktemp -d)"
}

subscriber_is_configured() {
  sf data query --target-org "$ORG_ALIAS" --use-tooling-api --json --query \
    "SELECT Id FROM PlatformEventSubscriberConfig WHERE DeveloperName = 'ArSignalSubscriber'" |
    node -e '
    const input = require("node:fs").readFileSync(0, "utf8");
    process.exit(JSON.parse(input).result.records.length > 0 ? 0 : 1);
  '
}

# A running subscription keeps the user it started with. Deploying the trigger as inactive and then
# as written starts a new one. Events published in between are not delivered to it.
restart_subscription() {
  step "Restarting the event subscription"
  node scripts/integration-app.mjs paused-trigger "$WORK_DIR/paused-trigger"
  sf project deploy start --target-org "$ORG_ALIAS" --metadata-dir "$WORK_DIR/paused-trigger" --wait 30
  sf project deploy start --target-org "$ORG_ALIAS" --source-dir force-app/main/default/triggers --wait 30
}

# A subscriber's running user is a username, so the config is rendered for this org.
configure_event_subscriber() {
  step "Running the event subscriber as the integration user"
  sf data query --target-org "$ORG_ALIAS" --json --query \
    "SELECT Username FROM User WHERE Username LIKE 'ar.integration.%@qtc-guard.example.com' AND IsActive = true" \
    >"$WORK_DIR/user.json"
  node scripts/integration-app.mjs subscriber "$WORK_DIR/user.json" "$WORK_DIR/subscriber"
  local restart=false
  subscriber_is_configured || restart=true
  sf project deploy start --target-org "$ORG_ALIAS" --metadata-dir "$WORK_DIR/subscriber" --wait 30
  if [[ "$restart" == "true" ]]; then
    restart_subscription
  fi
}

# A Quote has no approval queue, so the approvers are named: whoever holds Finance_Approver now.
# Run this script again after granting or removing that set.
configure_approval_process() {
  step "Naming the Finance approvers"
  sf data query --target-org "$ORG_ALIAS" --json --query \
    "SELECT Assignee.Username FROM PermissionSetAssignment WHERE PermissionSet.Name = 'Finance_Approver' AND Assignee.IsActive = true ORDER BY Assignee.Username" \
    >"$WORK_DIR/approvers.json"
  node scripts/approval-process.mjs "$WORK_DIR/approvers.json" "$WORK_DIR/approval"
  sf project deploy start --target-org "$ORG_ALIAS" --metadata-dir "$WORK_DIR/approval" --wait 30
}

# The private key stays on this machine. Only the certificate goes to the org.
ensure_key_pair() {
  if [[ -f "$KEY_FILE" && -f "$CERT_FILE" ]]; then
    return
  fi
  mkdir -p "$SECRETS_DIR"
  # MSYS_NO_PATHCONV stops Git Bash from rewriting the subject as a file path.
  # The umask keeps the key unreadable to others from the moment it exists.
  (umask 077 && MSYS_NO_PATHCONV=1 openssl req -x509 -newkey rsa:2048 -nodes -days 365     -subj "/CN=qtc-ar-integration" -keyout "$KEY_FILE" -out "$CERT_FILE" 2>/dev/null)
}

deploy_oauth_app() {
  step "Deploying the OAuth app for the integration user"
  ensure_key_pair
  node scripts/integration-app.mjs render "$CERT_FILE" "$WORK_DIR/app"
  sf project deploy start --target-org "$ORG_ALIAS" --metadata-dir "$WORK_DIR/app" --wait 30

  # The org generates the consumer key, so read it back.
  sf project retrieve start --target-org "$ORG_ALIAS" \
    --metadata ExtlClntAppGlobalOauthSettings:AR_Replay_App_glbl \
    --target-metadata-dir "$WORK_DIR/retrieved" --unzip --wait 30 >/dev/null
  sf org display --target-org "$ORG_ALIAS" --json |
    node scripts/integration-app.mjs connection "$WORK_DIR/retrieved" "$WORK_DIR/user.json" "$CONNECTION_FILE"
  echo "Connection details: $CONNECTION_FILE"
}

count_records() {
  sf data query --target-org "$ORG_ALIAS" --json --query "$1" |
    node -e '
    const input = require("node:fs").readFileSync(0, "utf8");
    console.log(JSON.parse(input).result.records.length);
  '
}

# The synthetic customers, opportunities and quotes (scripts/generate-data.mjs). Invoices are not
# loaded: they arrive as AR events, so that the integration user owns them. An import inserts, so it
# runs only on an org that has none of the data.
load_data() {
  step "Loading seed data"
  local accounts quotes
  accounts="$(count_records "SELECT Id FROM Account WHERE AR_Customer_Id__c LIKE 'AR-D%' LIMIT 1")"
  if [[ "$accounts" == "0" ]]; then
    sf data import tree --plan data/plan.json --target-org "$ORG_ALIAS"
    return
  fi
  quotes="$(count_records "SELECT Id FROM Quote WHERE Opportunity.Account.AR_Customer_Id__c LIKE 'AR-D%' LIMIT 1")"
  if [[ "$quotes" == "0" ]]; then
    echo "The seed data is partly loaded: there are customers but no quotes. Delete the accounts" >&2
    echo "whose AR_Customer_Id__c starts with AR-D, with their opportunities, and run again." >&2
    exit 1
  fi
  echo "The seed data is already loaded."
}

if org_answers; then
  step "Reusing scratch org '$ORG_ALIAS'"
elif alias_is_taken; then
  stop_on_silent_org
else
  create_org
fi
if [[ -n "$AFTER_ORG_SCRIPT" ]]; then
  ORG_ALIAS="$ORG_ALIAS" bash "$AFTER_ORG_SCRIPT"
fi
deploy_source
assign_permission_sets
create_integration_user
join_collections_team
load_knowledge_articles
make_work_dir
configure_approval_process
configure_event_subscriber
deploy_oauth_app
load_data
step "Done. Open the org with: sf org open --target-org $ORG_ALIAS"
