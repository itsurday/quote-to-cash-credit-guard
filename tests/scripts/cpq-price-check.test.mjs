// Runs scripts/cpq/price-check.sh against a stand-in `sf` command, so no org is touched.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { runScript, writeCommand } from "../helpers/bash.mjs";
import { scratchFolder } from "../helpers/scratch.mjs";

const script = fileURLToPath(new URL("../../scripts/cpq/price-check.sh", import.meta.url));

const FAKE_SF = `#!/usr/bin/env bash
echo "$*" >> "$FAKE_SF_LOG"
case "$1 $2" in
  "apex run")
    echo "Execute Anonymous: System.debug('CPQ_QUOTE_ID=' + quotes[0].Id);"
    echo "15:21:26.9 (43)|USER_DEBUG|[57]|ERROR|CPQ_QUOTE_ID=$FAKE_QUOTE_ID" ;;
  "api request")
    if [[ "$*" == *"QuoteReader"* ]]; then
      echo '{"record":{"SBQQ__NetAmount__c":0},"lineItems":[{"record":{"SBQQ__Quantity__c":3}}]}'
    else
      while [[ $# -gt 0 ]]; do [[ "$1" == "--body" ]] && cp "\${2#@}" "$FAKE_SENT"; shift; done
      cat "$FAKE_CALCULATED"
    fi ;;
esac
`;

const calculated = (netAmount, netPrice) => ({
  record: { SBQQ__NetAmount__c: netAmount },
  lineItems: [
    { record: { SBQQ__Quantity__c: 3, SBQQ__ListPrice__c: 100, SBQQ__NetPrice__c: netPrice } }
  ]
});

function runCheck({
  reply = JSON.stringify(calculated(300, 100)),
  quoteId = "a0z000000000001"
} = {}) {
  const directory = scratchFolder("price-check-test-");
  const file = (name) => join(directory, name);
  writeCommand(file("sf"), FAKE_SF);
  writeFileSync(file("calls.log"), "");
  writeFileSync(file("calculated.json"), reply);
  const result = runScript(script, {
    commandDirectory: directory,
    env: {
      ORG_ALIAS: "test-cpq",
      PRICE_CHECK_DIR: file("out"),
      FAKE_SF_LOG: file("calls.log"),
      FAKE_QUOTE_ID: quoteId,
      FAKE_CALCULATED: file("calculated.json"),
      FAKE_SENT: file("sent.json")
    }
  });
  return { ...result, file, calls: readFileSync(file("calls.log"), "utf8") };
}

describe("scripts/cpq/price-check.sh", () => {
  test("reads the quote, has CPQ calculate it and prints the prices", () => {
    const result = runCheck();
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /Net amount 300 \(quantity 3, list price 100, net price 100\)/);
    assert.match(result.calls, /QuoteReader&uid=a0z000000000001 .*--target-org test-cpq/);
    assert.match(result.calls, /QuoteCalculator --method PATCH/);
    const sent = JSON.parse(readFileSync(result.file("sent.json"), "utf8"));
    assert.equal(JSON.parse(sent.context).quote.lineItems[0].record.SBQQ__Quantity__c, 3);
  });

  test("fails when the quote comes back without a price", () => {
    const result = runCheck({ reply: JSON.stringify(calculated(null, null)) });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /no net amount/);
  });

  test("fails when the price is not the expected one", () => {
    const result = runCheck({ reply: JSON.stringify(calculated(0, 0)) });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /Expected a net amount of 300/);
  });

  test("shows the answer when CPQ returns something else than a quote", () => {
    const result = runCheck({ reply: '[{"errorCode":"APEX_ERROR","message":"not authorized"}]' });
    assert.notEqual(result.status, 0);
    assert.match(result.stderr, /not authorized/);
  });

  test("stops before calling CPQ when the quote was not created", () => {
    const result = runCheck({ quoteId: "" });
    assert.notEqual(result.status, 0);
    assert.doesNotMatch(result.calls, /api request/);
  });
});
