// The reset script deletes records, so every query in it must be limited to the synthetic demo data.
import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const script = readFileSync(new URL("../../scripts/apex/reset-demo.apex", import.meta.url), "utf8");

test("reset-demo.apex touches only the synthetic demo records", () => {
  const queries = script.match(/\[\s*SELECT[^\]]+\]/g);
  assert.equal(queries.length, 5);
  for (const query of queries) {
    assert.match(query, /LIKE 'INV-D%'|LIKE :demoInvoices|LIKE 'AR-D%'/, query);
  }
  assert.doesNotMatch(script, /delete accounts|delete \[\s*SELECT Id FROM Account/);
});
