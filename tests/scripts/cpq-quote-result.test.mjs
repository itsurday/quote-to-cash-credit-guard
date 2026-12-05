// Reads the quote model that the CPQ calculator returns.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readPrices } from "../../scripts/cpq/quote-result.mjs";

const line = (record) => ({ record });

const model = (netAmount, lines) => ({
  record: { Id: "a0q000000000001", SBQQ__NetAmount__c: netAmount },
  lineItems: lines
});

const priced = line({ SBQQ__Quantity__c: 3, SBQQ__ListPrice__c: 100, SBQQ__NetPrice__c: 100 });

describe("scripts/cpq/quote-result.mjs", () => {
  test("returns the net amount and the price of each line", () => {
    assert.deepEqual(readPrices(model(300, [priced])), {
      netAmount: 300,
      lines: [{ quantity: 3, listPrice: 100, netPrice: 100 }]
    });
  });

  test("keeps a net price of zero", () => {
    const free = line({ SBQQ__Quantity__c: 1, SBQQ__ListPrice__c: 100, SBQQ__NetPrice__c: 0 });
    assert.equal(readPrices(model(0, [free])).lines[0].netPrice, 0);
  });

  test("refuses a model without quote lines", () => {
    assert.throws(() => readPrices(model(0, [])), /no quote lines/);
    assert.throws(() => readPrices({ record: {} }), /no quote lines/);
  });

  test("refuses a quote that was not calculated", () => {
    assert.throws(() => readPrices(model(null, [priced])), /no net amount/);
  });

  test("refuses a line without a net price", () => {
    const unpriced = line({ SBQQ__Quantity__c: 3, SBQQ__ListPrice__c: 100 });
    assert.throws(() => readPrices(model(300, [priced, unpriced])), /line 2 has no net price/);
  });
});
