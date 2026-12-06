// Runs scripts/cpq/load-catalog.sh against a stand-in `sf` command, so no org is touched.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { runScript, writeCommand } from "../helpers/bash.mjs";
import { cpqAnswer } from "../helpers/cpq-answer.mjs";
import { scratchFolder } from "../helpers/scratch.mjs";

const script = fileURLToPath(new URL("../../scripts/cpq/load-catalog.sh", import.meta.url));

const FAKE_SF = `#!/usr/bin/env bash
echo "$*" >> "$FAKE_SF_LOG"
case "$1 $2" in
  "data query")
    if [[ "$*" == *"CloudIntegrationUser"* ]]; then
      echo "{\\"status\\":0,\\"result\\":{\\"records\\":$FAKE_CALCULATING_USERS}}"
    elif [[ "$*" == *"FROM Pricebook2"* ]]; then
      echo '{"status":0,"result":{"records":[{"Id":"01s000000000001AAA"}]}}'
    else
      echo "{\\"status\\":0,\\"result\\":{\\"records\\":$FAKE_EXISTING}}"
    fi ;;
  "api request")
    if [[ -n "$FAKE_REQUEST_ERROR" ]]; then echo "$FAKE_REQUEST_ERROR"; exit 1; fi
    ${cpqAnswer} ;;
  "org assign")
    if [[ -n "$FAKE_ASSIGN_ERROR" ]]; then echo "$FAKE_ASSIGN_ERROR"; exit 1; fi ;;
esac
`;

const PLATFORM_USER = [{ Username: "cloud@00dexample" }];

function runLoad({
  existing = [],
  failing = "",
  assignError = "",
  users = PLATFORM_USER,
  requestError = ""
} = {}) {
  const directory = scratchFolder("load-catalog-test-");
  const file = (name) => join(directory, name);
  writeCommand(file("sf"), FAKE_SF);
  writeFileSync(file("calls.log"), "");
  const result = runScript(script, {
    commandDirectory: directory,
    env: {
      ORG_ALIAS: "test-cpq",
      CATALOG_DIR: "",
      CATALOG_OUT_DIR: file("out"),
      FAKE_SF_LOG: file("calls.log"),
      FAKE_EXISTING: JSON.stringify(existing),
      FAKE_FAILING_OBJECT: failing,
      FAKE_ASSIGN_ERROR: assignError,
      FAKE_REQUEST_ERROR: requestError,
      FAKE_CALCULATING_USERS: JSON.stringify(users)
    }
  });
  return { ...result, file, calls: readFileSync(file("calls.log"), "utf8") };
}

const upserted = (calls) =>
  [...calls.matchAll(/composite\/sobjects\/(\w+)\/QTC_Key__c --method PATCH/g)].map((m) => m[1]);

describe("scripts/cpq/load-catalog.sh", () => {
  test("deploys the key fields, gives access to them and then upserts in the order of the plan", () => {
    const result = runLoad();
    assert.equal(result.status, 0, result.stderr);
    const at = (text) => result.calls.indexOf(text);
    assert.ok(at("project deploy start --target-org test-cpq --source-dir cpq-app") >= 0);
    assert.ok(at("org assign permset --name CPQ_Catalog_Admin") > at("project deploy start"));
    assert.ok(at("composite/sobjects") > at("org assign permset"));
    assert.match(result.calls, /data update record --sobject Pricebook2 .*IsActive=true/);
    assert.deepEqual(upserted(result.calls), [
      "SBQQ__DiscountSchedule__c",
      "SBQQ__DiscountTier__c",
      "Product2",
      "PricebookEntry",
      "SBQQ__ProductOption__c",
      "SBQQ__SummaryVariable__c",
      "SBQQ__PriceRule__c",
      "SBQQ__PriceCondition__c",
      "SBQQ__PriceAction__c"
    ]);
    assert.match(result.stdout, /Product2: 5 created, 0 updated/);
  });

  test("sends create-only fields for new records only", () => {
    const fresh = runLoad();
    const sent = (result) => readFileSync(result.file("out/PricebookEntry.body.json"), "utf8");
    assert.match(sent(fresh), /"Pricebook2Id":"01s000000000001AAA"/);
    const again = runLoad({ existing: [{ QTC_Key__c: "qtc-price-ad-package" }] });
    assert.equal(again.status, 0, again.stderr);
    const [first, second] = JSON.parse(sent(again)).records;
    assert.equal(first.Pricebook2Id, undefined);
    assert.equal(second.Pricebook2Id, "01s000000000001AAA");
  });

  test("lets the platform integration user read the rules before it loads one", () => {
    const { calls } = runLoad();
    const licence = calls.indexOf(
      "org assign permsetlicense --name SalesforceCPQ_CPQStandardPerm --on-behalf-of cloud@00dexample"
    );
    const set = calls.indexOf(
      "org assign permset --name CPQ_Calculation_Rules_Read --on-behalf-of cloud@00dexample"
    );
    assert.ok(licence >= 0 && set > licence, calls);
    assert.ok(calls.indexOf("composite/sobjects") > set);
  });

  test("loads nothing when the org has no platform integration user", () => {
    const result = runLoad({ users: [] });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /platform integration user/);
    assert.doesNotMatch(result.calls, /composite\/sobjects/);
  });

  test("stops when an assignment fails for another reason", () => {
    const result = runLoad({ assignError: "The user license doesn't allow the permission" });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /license doesn't allow/);
  });

  test("goes on when the access is already assigned", () => {
    const result = runLoad({ assignError: "Duplicate PermissionSetAssignment" });
    assert.equal(result.status, 0, result.stderr);
  });

  test("shows the answer when the request itself fails", () => {
    const result = runLoad({ requestError: '[{"errorCode":"JSON_PARSER_ERROR"}]' });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /JSON_PARSER_ERROR/);
  });

  test("stops at the first object the org refuses and shows why", () => {
    const result = runLoad({ failing: "Product2" });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /FIELD_CUSTOM_VALIDATION_EXCEPTION/);
    assert.equal(upserted(result.calls).at(-1), "Product2");
  });
});
