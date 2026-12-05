// The demo quote script writes to the org, so it must stay on the synthetic showcase customer.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const script = readFileSync(new URL("../../scripts/apex/demo-quote.apex", import.meta.url), "utf8");

test("demo-quote.apex quotes the synthetic showcase customer at a 20% discount", () => {
  assert.match(script, /AR_Customer_Id__c = 'AR-D001'/);
  assert.match(script, /Discount = 20\b/);
});

test("demo-quote.apex deletes only the quote it made before", () => {
  const deletes = script.match(/\bdelete\b[^;]*;/g);
  assert.deepEqual(deletes, ["delete previous;"]);
  assert.match(script, /previous = \[[^\]]*WHERE Name = :quoteName AND OpportunityId = :deal\.Id/);
});
