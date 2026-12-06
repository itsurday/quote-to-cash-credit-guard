import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { compareQuote } from "../../tools/cpq-golden/compare.mjs";

const expected = {
  name: "ten units",
  expectedNetAmount: 950,
  lines: [
    { product: "QTC-AD-PACKAGE", quantity: 1, expectedNetTotal: 0 },
    { product: "QTC-SPONSORED-LISTINGS", quantity: 10, expectedNetTotal: 950 }
  ]
};

const priced = (change = () => {}) => {
  const quote = {
    netAmount: 950,
    lines: [
      { product: "QTC-AD-PACKAGE", netTotal: 0 },
      { product: "QTC-SPONSORED-LISTINGS", netTotal: 950 }
    ]
  };
  change(quote);
  return quote;
};

describe("compareQuote", () => {
  test("passes when every line and the quote total match", () => {
    const result = compareQuote(expected, priced());
    assert.deepEqual(result, {
      name: "ten units",
      expectedNetAmount: 950,
      actualNetAmount: 950,
      passed: true,
      differences: []
    });
  });

  test("ignores the order of the lines", () => {
    const result = compareQuote(
      expected,
      priced((quote) => quote.lines.reverse())
    );
    assert.equal(result.passed, true);
  });

  test("compares to the cent: floating point noise passes, one cent fails", () => {
    const noise = compareQuote(
      expected,
      priced((quote) => (quote.netAmount = 950.0000001))
    );
    assert.equal(noise.passed, true);
    const cent = compareQuote(
      expected,
      priced((quote) => (quote.netAmount = 950.01))
    );
    assert.equal(cent.passed, false);
  });

  test("names the line whose net total differs", () => {
    const result = compareQuote(
      expected,
      priced((quote) => (quote.lines[1].netTotal = 900))
    );
    assert.equal(result.passed, false);
    assert.deepEqual(result.differences, [
      "Line QTC-SPONSORED-LISTINGS: expected 950.00, got 900.00"
    ]);
  });

  test("reports a different quote total", () => {
    const result = compareQuote(
      expected,
      priced((quote) => (quote.netAmount = 900))
    );
    assert.equal(result.actualNetAmount, 900);
    assert.deepEqual(result.differences, ["Quote net amount: expected 950.00, got 900.00"]);
  });

  test("reports a missing line and an unexpected line", () => {
    const missing = compareQuote(
      expected,
      priced((quote) => quote.lines.pop())
    );
    assert.deepEqual(missing.differences, [
      "Line QTC-SPONSORED-LISTINGS: expected 950.00, not priced"
    ]);
    const extra = compareQuote(
      expected,
      priced((quote) => quote.lines.push({ product: "QTC-DISPLAY-ADS", netTotal: 5 }))
    );
    assert.deepEqual(extra.differences, ["Line QTC-DISPLAY-ADS: not expected, got 5.00"]);
  });
});
