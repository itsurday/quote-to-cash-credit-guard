// Runs scripts/setup.sh against a stand-in `sf` command, so no org is touched.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { runScript, writeCommand } from "../helpers/bash.mjs";
import { cpqAnswer } from "../helpers/cpq-answer.mjs";
import { scratchFolder } from "../helpers/scratch.mjs";

const script = fileURLToPath(new URL("../../scripts/setup.sh", import.meta.url));

const FAKE_SF = `#!/usr/bin/env bash
echo "$*" >> "$FAKE_SF_LOG"
case "$1 $2" in
  "data query")
    if [[ "$*" == *"CloudIntegrationUser"* ]]; then
      echo '{"status":0,"result":{"records":[{"Username":"cloud@00dexample"}]}}'
    elif [[ "$*" == *"FROM Pricebook2"* ]]; then
      echo '{"status":0,"result":{"records":[{"Id":"01s000000000001AAA"}]}}'
    elif [[ "$*" == *"QTC_Key__c"* ]]; then
      echo '{"status":0,"result":{"records":[]}}'
    elif [[ "$*" == *"FROM SlaProcess"* ]]; then
      echo "{\\"status\\":0,\\"result\\":{\\"records\\":$FAKE_SLA_PROCESSES}}"
    elif [[ "$*" == *"FROM PlatformEventSubscriberConfig"* ]]; then
      echo "{\\"status\\":0,\\"result\\":{\\"records\\":$FAKE_SUBSCRIBERS}}"
    elif [[ "$*" == *"FROM Quote"* ]]; then
      echo "{\\"status\\":0,\\"result\\":{\\"records\\":$FAKE_SEEDED_QUOTES}}"
    elif [[ "$*" == *"FROM Account"* ]]; then
      echo "{\\"status\\":0,\\"result\\":{\\"records\\":$FAKE_SEEDED_ACCOUNTS}}"
    elif [[ "$*" == *"FROM PermissionSetAssignment"* ]]; then
      echo '{"status":0,"result":{"records":[{"Assignee":{"Username":"finance@example.com"}}]}}'
    elif [[ "$*" == *"FROM User"* ]]; then
      echo '{"status":0,"result":{"records":[{"Username":"ar.integration.00d@qtc-guard.example.com"}]}}'
    else
      [[ "$FAKE_ORG_ANSWERS" == "true" ]]
    fi ;;
  "project deploy")
    if [[ "$*" == *"/sharingRules --wait"* ]]; then
      echo x >> "$FAKE_SF_LOG.full"
      if (( $(wc -l < "$FAKE_SF_LOG.full") <= FAKE_DEPLOY_FAILURES )); then echo "$FAKE_DEPLOY_ERROR"; exit 1; fi
    fi ;;
  "apex run")
    [[ "$*" == *"cpq-quote.apex"* ]] && echo "1|USER_DEBUG|[1]|ERROR|CPQ_QUOTE_ID=a0z000000000001"
    [[ "$FAKE_APEX_FAILS" != "true" ]] ;;
  "api request")
    if [[ "$*" == *"composite/sobjects"* ]]; then ${cpqAnswer}; exit; fi
    line='{"record":{"SBQQ__Quantity__c":3,"SBQQ__ListPrice__c":100,"SBQQ__NetPrice__c":100}}'
    echo "{\\"record\\":{\\"SBQQ__NetAmount__c\\":300},\\"lineItems\\":[$line]}" ;;
  "org assign")
    if [[ -n "$FAKE_ASSIGN_ERROR" ]]; then echo "$FAKE_ASSIGN_ERROR"; exit 1; fi ;;
  "org display") echo '{"status":0,"result":{"instanceUrl":"https://example.scratch.my.salesforce.com","accessToken":"SECRET-TOKEN"}}' ;;
  "project retrieve")
    while [[ $# -gt 0 ]]; do [[ "$1" == "--target-metadata-dir" ]] && target="$2"; shift; done
    mkdir -p "$target/unpackaged/unpackaged/extlClntAppGlobalOauthSets"
    echo "<x><consumerKey>FAKE-CONSUMER-KEY</consumerKey></x>" > "$target/unpackaged/unpackaged/extlClntAppGlobalOauthSets/AR_Replay_App_glbl.ecaGlblOauth" ;;
  "package install") [[ "$FAKE_INSTALL_FAILS" != "true" ]] ;;
  "package installed")
    if [[ "$FAKE_CPQ_INSTALLED" == "true" ]] || grep -q "^package install --package" "$FAKE_SF_LOG"; then
      echo '{"status":0,"result":[{"SubscriberPackageNamespace":"SBQQ"}]}'
    else
      echo '{"status":0,"result":[]}'
    fi ;;
  "alias list") echo "{\\"status\\":0,\\"result\\":$FAKE_ALIASES}" ;;
  "org list") echo "{\\"status\\":0,\\"result\\":[{\\"name\\":\\"ActiveScratchOrgs\\",\\"max\\":20,\\"remaining\\":$FAKE_REMAINING},{\\"name\\":\\"DailyScratchOrgs\\",\\"max\\":40,\\"remaining\\":40}]}" ;;
  *) exit 0 ;;
esac
`;

function runSetup({
  answers = false,
  aliases = [],
  remaining = 10,
  allowCreate = true,
  apexFails = false,
  assignError = "",
  subscribers = [],
  slaProcesses = [],
  seededAccounts = [],
  seededQuotes = [],
  deployFailures = 0,
  deployError = "",
  cpqInstalled = false,
  installFails = false,
  target = script,
  directory = scratchFolder("setup-test-")
} = {}) {
  const log = join(directory, "calls.log");
  writeCommand(join(directory, "sf"), FAKE_SF);
  writeFileSync(log, "");
  const result = runScript(target, {
    commandDirectory: directory,
    env: {
      ORG_ALIAS: "test-alias",
      // Set every input, so the caller's environment cannot change a result.
      ALLOW_CREATE: String(allowCreate),
      DEV_HUB: "test-hub",
      SET_DEFAULT: "true",
      FAKE_SF_LOG: log,
      FAKE_ORG_ANSWERS: String(answers),
      FAKE_ALIASES: JSON.stringify(aliases),
      FAKE_REMAINING: String(remaining),
      FAKE_APEX_FAILS: String(apexFails),
      FAKE_ASSIGN_ERROR: assignError,
      FAKE_SUBSCRIBERS: JSON.stringify(subscribers),
      FAKE_SLA_PROCESSES: JSON.stringify(slaProcesses),
      FAKE_SEEDED_ACCOUNTS: JSON.stringify(seededAccounts),
      FAKE_SEEDED_QUOTES: JSON.stringify(seededQuotes),
      FAKE_DEPLOY_FAILURES: String(deployFailures),
      FAKE_DEPLOY_ERROR: deployError,
      SHARING_PAUSE_SECONDS: "0",
      SCRATCH_DEF: "",
      AFTER_ORG_SCRIPT: "",
      CPQ_ORG_ALIAS: "",
      FAKE_CPQ_INSTALLED: String(cpqInstalled),
      FAKE_INSTALL_FAILS: String(installFails),
      // Keys and connection details go to the throwaway folder, never to the project's .secrets.
      SECRETS_DIR: join(directory, "secrets"),
      CPQ_SECRETS_DIR: join(directory, "cpq-secrets"),
      PRICE_CHECK_DIR: join(directory, "price-check"),
      CATALOG_DIR: "",
      CATALOG_OUT_DIR: join(directory, "catalog"),
      FAKE_FAILING_OBJECT: ""
    }
  });
  return { ...result, directory, calls: readFileSync(log, "utf8") };
}

describe("scripts/setup.sh", () => {
  test("reuses an org that answers", () => {
    const result = runSetup({ answers: true });
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(result.calls, /org create scratch/);
  });

  test("creates an org when the alias is unknown", () => {
    const result = runSetup();
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.calls, /org create scratch .*--alias test-alias/);
  });

  test("does not replace a known org that fails to answer", () => {
    const result = runSetup({ aliases: [{ alias: "test-alias", value: "someone@example.com" }] });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /does not answer/);
    assert.doesNotMatch(result.calls, /org create scratch/);
  });

  test("refuses to create an org when the Dev Hub is nearly out", () => {
    const result = runSetup({ remaining: 2 });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /Fewer than 3/);
    assert.doesNotMatch(result.calls, /org create scratch/);
  });

  test("never creates an org when creation is switched off", () => {
    const result = runSetup({ allowCreate: false });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /ALLOW_CREATE=false/);
    assert.doesNotMatch(result.calls, /org create scratch/);
  });

  test("assigns the admin set and creates the integration user after the deploy", () => {
    const { status, stderr, calls } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    const deploy = calls.indexOf("project deploy start --target-org test-alias --source-dir");
    const user = calls.indexOf("apex run --file scripts/apex/integration-user.apex");
    assert.ok(deploy >= 0 && user > deploy, calls);
    assert.match(calls, /org assign permset --name AR_Admin/);
  });

  // The platform refuses an assignment rule that names a queue created in the same deployment.
  test("deploys the queue before the rest of the source", () => {
    const { status, stderr, calls } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    const deploys = calls.split("\n").filter((line) => line.startsWith("project deploy start"));
    assert.match(deploys[0], /--source-dir force-app\/main\/default\/queues/);
    assert.doesNotMatch(deploys[0], /--source-dir force-app( |$)/);
    assert.match(deploys[1], /--source-dir force-app.main.default.classes( |$)/);
  });

  // A new org can still be recalculating sharing when the sharing rules arrive.
  const BUSY = "Opportunity.Opportunities_Finance: sharing operation already in progress";
  const fullDeploys = (calls) => calls.match(/sharingRules --wait/g)?.length ?? 0;

  // The same deployment that makes accounts private starts a recalculation, and a failed deployment
  // rolls both back, so the rules must follow in a deployment of their own.
  test("deploys the sharing rules after everything else, on their own", () => {
    const { status, stderr, calls } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    const deploys = calls.match(/^project deploy start.*$/gm);
    assert.doesNotMatch(deploys[1], /sharingRules/);
    assert.match(deploys[2], /--source-dir force-app.main.default.sharingRules --wait/);
    assert.doesNotMatch(deploys[2], /classes/);
  });

  test("deploys again while the org is still recalculating sharing", () => {
    const result = runSetup({ answers: true, deployFailures: 2, deployError: BUSY });
    assert.equal(result.status, 0, result.stderr);
    assert.equal(fullDeploys(result.calls), 3);
    assert.match(result.stdout, /still recalculating sharing/);
  });

  test("gives up when sharing stays busy, and shows the error", () => {
    const result = runSetup({ answers: true, deployFailures: 99, deployError: BUSY });
    assert.equal(result.status, 1);
    assert.equal(fullDeploys(result.calls), 10);
    assert.match(result.stdout, /sharing operation already in progress/);
    assert.doesNotMatch(result.calls, /org assign permset/);
  });

  test("does not repeat a deploy that fails for another reason", () => {
    const result = runSetup({ answers: true, deployFailures: 1, deployError: "Invalid type" });
    assert.equal(result.status, 1);
    assert.equal(fullDeploys(result.calls), 1);
    assert.match(result.stdout, /Invalid type/);
  });

  // Once a case or entitlement has used an SLA process, the platform refuses to update it.
  test("leaves an existing SLA process alone, says so, and deploys everything else", () => {
    const { status, stderr, stdout, calls } = runSetup({
      answers: true,
      slaProcesses: [{ Id: "550000000000001" }]
    });
    assert.equal(status, 0, stderr);
    assert.match(stdout, /Collections SLA.*not redeployed/);
    const full = calls.split("\n").filter((line) => line.startsWith("project deploy start"))[1];
    assert.doesNotMatch(full, /entitlementProcesses/);
    assert.doesNotMatch(full, /--source-dir force-app( |$)/);
    for (const folder of ["flows", "classes", "assignmentRules", "milestoneTypes", "settings"]) {
      assert.match(full, new RegExp(`--source-dir force-app/main/default/${folder}( |$)`));
    }
  });

  test("makes the admin a collections agent after the deploy", () => {
    const { status, stderr, calls } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    const deploy = calls.indexOf("project deploy start --target-org test-alias --source-dir");
    const agent = calls.indexOf("apex run --file scripts/apex/collections-agent.apex");
    assert.ok(deploy >= 0 && agent > deploy, calls);
    assert.match(calls, /org assign permset --name Collections_Agent/);
  });

  test("deploys the OAuth app and records how to connect to it", () => {
    const { status, stderr, calls, directory } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    assert.match(calls, /project deploy start .*--metadata-dir/);
    const connection = JSON.parse(
      readFileSync(join(directory, "secrets", "ar-integration.connection.json"), "utf8")
    );
    assert.deepEqual(connection, {
      instanceUrl: "https://example.scratch.my.salesforce.com",
      username: "ar.integration.00d@qtc-guard.example.com",
      consumerKey: "FAKE-CONSUMER-KEY"
    });
    assert.ok(existsSync(join(directory, "secrets", "ar-integration.key")));
  });

  test("makes the event subscriber run as the integration user", () => {
    const { status, stderr, calls } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    const user = calls.indexOf("apex run --file scripts/apex/integration-user.apex");
    const subscriber = calls.search(/project deploy start .*--metadata-dir \S+\/subscriber /);
    assert.ok(user >= 0 && subscriber > user, calls);
  });

  // A running subscription keeps its old user until it is stopped and started again.
  test("restarts the subscription after it configures a subscriber for the first time", () => {
    const { status, stderr, calls } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    const configured = calls.indexOf("/subscriber ");
    const paused = calls.indexOf("/paused-trigger ");
    const started = calls.lastIndexOf("--source-dir force-app/main/default/triggers");
    assert.ok(configured >= 0 && paused > configured && started > paused, calls);
  });

  test("leaves a configured subscription running", () => {
    const { status, stderr, calls } = runSetup({ answers: true, subscribers: [{ Id: "7p1" }] });
    assert.equal(status, 0, stderr);
    assert.equal(calls.includes("/paused-trigger"), false, calls);
  });

  // The approvers are the people who hold the set, so it is assigned before they are read.
  test("deploys the approval process for whoever holds Finance_Approver", () => {
    const { status, stderr, calls } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    const assigned = calls.indexOf("org assign permset --name Finance_Approver");
    const read = calls.indexOf("FROM PermissionSetAssignment");
    const deployed = calls.search(/project deploy start .*--metadata-dir \S+\/approval /);
    assert.ok(assigned >= 0 && read > assigned && deployed > read, calls);
  });

  test("keeps the key it already has", () => {
    const first = runSetup({ answers: true });
    const keyFile = join(first.directory, "secrets", "ar-integration.key");
    const key = readFileSync(keyFile, "utf8");
    const second = runSetup({ answers: true, directory: first.directory });
    assert.equal(second.status, 0, second.stderr);
    assert.equal(readFileSync(keyFile, "utf8"), key);
  });

  test("prints neither the key nor an access token", () => {
    const { stdout, stderr } = runSetup({ answers: true });
    assert.doesNotMatch(stdout + stderr, /PRIVATE KEY|SECRET-TOKEN/);
  });

  test("runs again on an org that already has the assignment", () => {
    const { status, stderr } = runSetup({
      answers: true,
      assignError: "Duplicate PermissionSetAssignment. Assignee: 005; Permission Set: 0PS"
    });
    assert.equal(status, 0, stderr);
  });

  test("stops on any other assignment error", () => {
    const { status, stderr } = runSetup({ answers: true, assignError: "Licence limit exceeded" });
    assert.notEqual(status, 0);
    assert.match(stderr, /Licence limit exceeded/);
  });

  test("stops when the integration user cannot be created", () => {
    const { status, calls } = runSetup({ answers: true, apexFails: true });
    assert.notEqual(status, 0);
    assert.doesNotMatch(calls, /--metadata-dir/);
  });

  test("loads the seed data with the import plan, after the access it needs", () => {
    const { status, stderr, calls } = runSetup({ answers: true });
    assert.equal(status, 0, stderr);
    const assigned = calls.indexOf("org assign permset --name AR_Admin");
    const imported = calls.indexOf(
      "data import tree --plan data/plan.json --target-org test-alias"
    );
    assert.ok(assigned >= 0 && imported > assigned, calls);
  });

  test("does not load the seed data twice", () => {
    const { status, stderr, stdout, calls } = runSetup({
      answers: true,
      seededAccounts: [{ Id: "001" }],
      seededQuotes: [{ Id: "0Q0" }]
    });
    assert.equal(status, 0, stderr);
    assert.match(stdout, /already loaded/);
    assert.doesNotMatch(calls, /data import tree/);
  });

  // Each file of the plan is its own request, so a failed run can leave the parents behind.
  test("stops, and says what to do, when only part of the seed data is there", () => {
    const { status, stderr, calls } = runSetup({ answers: true, seededAccounts: [{ Id: "001" }] });
    assert.equal(status, 1);
    assert.match(stderr, /partly loaded/);
    assert.doesNotMatch(calls, /data import tree/);
  });
});

const cpqScript = fileURLToPath(new URL("../../scripts/setup-cpq.sh", import.meta.url));

describe("scripts/setup-cpq.sh", () => {
  const runCpq = (options) => runSetup({ target: cpqScript, ...options });

  test("setup.sh alone uses the project definition and installs no package", () => {
    const result = runSetup();
    assert.match(result.calls, /org create scratch .*config\/project-scratch-def\.json/);
    assert.doesNotMatch(result.calls, /package|SBQQ|CPQ/);
  });

  test("creates its own org from the CPQ definition, whatever ORG_ALIAS the caller has", () => {
    const result = runCpq();
    assert.equal(result.status, 0, result.stderr);
    const create = result.calls
      .split(String.fromCharCode(10))
      .find((call) => call.startsWith("org create scratch"));
    assert.match(create, /config\/cpq-scratch-def\.json --alias qtc-cpq /);
    assert.doesNotMatch(create, /--set-default/);
    assert.doesNotMatch(result.calls, /test-alias/);
  });

  test("installs the package and assigns CPQ access before it deploys", () => {
    const { calls } = runCpq();
    const at = (text) => {
      const index = calls.indexOf(text);
      assert.notEqual(index, -1, `missing: ${text}`);
      return index;
    };
    const order = [
      "package install --package 04tal000007EVZNAA4 --target-org qtc-cpq --security-type AllUsers",
      "org assign permsetlicense --name SalesforceCPQ_CPQStandardPerm --target-org qtc-cpq",
      "org assign permset --name SBQQ__SteelBrickCPQPSLAccess --target-org qtc-cpq",
      "org assign permset --name SBQQ__SteelBrickCPQAdmin --target-org qtc-cpq",
      "project deploy start --target-org qtc-cpq"
    ].map(at);
    assert.deepEqual(
      order,
      order.toSorted((a, b) => a - b)
    );
  });

  test("keeps its key pair apart, whatever SECRETS_DIR the caller has", () => {
    const { status, stderr, directory } = runCpq();
    assert.equal(status, 0, stderr);
    assert.ok(existsSync(join(directory, "cpq-secrets", "ar-integration.connection.json")));
    assert.ok(!existsSync(join(directory, "secrets")));
  });

  test("has CPQ calculate a quote once the project is deployed", () => {
    const { status, stderr, stdout, calls } = runCpq();
    assert.equal(status, 0, stderr);
    assert.match(stdout, /Net amount 300/);
    assert.ok(calls.indexOf("QuoteCalculator") > calls.indexOf("/sharingRules --wait"));
  });

  test("loads the catalogue, then configures the CPQ quote gate as the last step", () => {
    const { status, stderr, calls } = runCpq();
    assert.equal(status, 0, stderr);
    const lines = calls.trim().split("\n");
    assert.match(
      lines.at(-1),
      /project deploy start --target-org qtc-cpq --metadata-dir \S+\/approval /
    );
    assert.ok(calls.indexOf("composite/sobjects") > calls.indexOf("QuoteCalculator"));
    assert.ok(calls.lastIndexOf("composite/sobjects") < calls.lastIndexOf("--source-dir cpq-app"));
    assert.match(calls, /org assign permset --name CPQ_Quote_Credit_Read --target-org qtc-cpq/);
  });

  test("reuses an org that already has the package", () => {
    const result = runCpq({ answers: true, cpqInstalled: true });
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(result.calls, /org create scratch|package install --package/);
    assert.match(result.calls, /project deploy start --target-org qtc-cpq/);
  });

  test("stops before it deploys when the package does not install", () => {
    const result = runCpq({ installFails: true });
    assert.notEqual(result.status, 0);
    assert.doesNotMatch(result.calls, /project deploy start/);
  });

  test("accepts access that is already assigned", () => {
    const result = runCpq({
      answers: true,
      cpqInstalled: true,
      assignError: "Duplicate PermissionSetAssignment"
    });
    assert.equal(result.status, 0, result.stderr);
  });
});
