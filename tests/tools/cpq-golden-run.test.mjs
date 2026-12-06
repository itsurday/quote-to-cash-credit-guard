import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import {
  buildCreateRequest,
  buildDeleteRequest,
  readCreated,
  readPriced,
  runGolden
} from "../../tools/cpq-golden/golden.mjs";
import { formatTable } from "../../tools/cpq-golden/report.mjs";

const fixture = JSON.parse(
  readFileSync(new URL("../../fixtures/cpq/golden-quotes.json", import.meta.url), "utf8")
);

const catalogue = {
  pricebookId: "01sPB",
  products: Object.fromEntries(
    ["QTC-AD-PACKAGE", "QTC-SPONSORED-LISTINGS", "QTC-DISPLAY-ADS", "QTC-CAMPAIGN-ANALYTICS"].map(
      (code) => [code, { productId: `prod-${code}`, entryId: `entry-${code}` }]
    )
  ),
  options: {
    "QTC-SPONSORED-LISTINGS": "opt-SL",
    "QTC-DISPLAY-ADS": "opt-DA",
    "QTC-CAMPAIGN-ANALYTICS": "opt-CA"
  }
};

describe("the golden fixture", () => {
  test("has five quotes, each with its arithmetic, and totals that add up", () => {
    assert.equal(fixture.quotes.length, 5);
    for (const quote of fixture.quotes) {
      assert.ok(quote.arithmetic.length > 20, `${quote.name} shows its arithmetic`);
      const sum = quote.lines.reduce((total, line) => total + line.expectedNetTotal, 0);
      assert.equal(sum, quote.expectedNetAmount, quote.name);
    }
  });
});

describe("buildCreateRequest", () => {
  const body = buildCreateRequest(fixture.quotes[1], catalogue);
  const byId = (id) => body.compositeRequest.find((part) => part.referenceId === id);

  test("is one all-or-nothing composite call: account, quote, then one line per line", () => {
    assert.equal(body.allOrNone, true);
    assert.deepEqual(
      body.compositeRequest.map((part) => part.referenceId),
      ["account", "quote", "line0", "line1"]
    );
  });

  test("uses the standard price book and the account just created", () => {
    assert.equal(byId("quote").body.SBQQ__PricebookId__c, "01sPB");
    assert.equal(byId("quote").body.SBQQ__Account__c, "@{account.id}");
  });

  test("makes the first line the bundle and the other lines its options", () => {
    assert.equal(byId("line0").body.SBQQ__RequiredBy__c, undefined);
    assert.equal(byId("line1").body.SBQQ__RequiredBy__c, "@{line0.id}");
    assert.equal(byId("line1").body.SBQQ__ProductOption__c, "opt-SL");
    assert.equal(byId("line1").body.SBQQ__Quantity__c, 10);
    assert.equal(byId("line1").body.SBQQ__PricebookEntryId__c, "entry-QTC-SPONSORED-LISTINGS");
  });

  test("names the product that the catalogue lacks", () => {
    const broken = { ...catalogue, products: {} };
    assert.throws(() => buildCreateRequest(fixture.quotes[0], broken), /QTC-AD-PACKAGE/);
  });
});

describe("readCreated and buildDeleteRequest", () => {
  const answer = (statuses) => ({
    compositeResponse: statuses.map(([referenceId, httpStatusCode, body]) => ({
      referenceId,
      httpStatusCode,
      body
    }))
  });

  test("reads the account and quote ids", () => {
    const created = readCreated(
      answer([
        ["account", 201, { id: "001A" }],
        ["quote", 201, { id: "a0zQ" }]
      ])
    );
    assert.deepEqual(created, { accountId: "001A", quoteId: "a0zQ" });
    assert.deepEqual(
      buildDeleteRequest(created).compositeRequest.map((part) => [part.method, part.url]),
      [
        ["DELETE", "/services/data/v68.0/sobjects/SBQQ__Quote__c/a0zQ"],
        ["DELETE", "/services/data/v68.0/sobjects/Account/001A"]
      ]
    );
  });

  test("shows the org's message when a part was refused", () => {
    const refused = answer([
      ["account", 400, [{ errorCode: "PROCESSING_HALTED", message: "halted" }]],
      ["quote", 400, [{ errorCode: "REQUIRED_FIELD_MISSING", message: "no pricebook" }]]
    ]);
    assert.throws(() => readCreated(refused), /REQUIRED_FIELD_MISSING: no pricebook/);
  });
});

describe("readPriced", () => {
  test("reads the quote total and each line's product and net total", () => {
    const model = {
      record: { SBQQ__NetAmount__c: 950 },
      lineItems: [
        { record: { SBQQ__ProductCode__c: "QTC-AD-PACKAGE", SBQQ__NetTotal__c: 0 } },
        { record: { SBQQ__ProductCode__c: "QTC-SPONSORED-LISTINGS", SBQQ__NetTotal__c: 950 } }
      ]
    };
    assert.deepEqual(readPriced(model), {
      netAmount: 950,
      lines: [
        { product: "QTC-AD-PACKAGE", netTotal: 0 },
        { product: "QTC-SPONSORED-LISTINGS", netTotal: 950 }
      ]
    });
  });

  test("refuses an answer that is not a priced quote", () => {
    assert.throws(() => readPriced([{ errorCode: "APEX_ERROR" }]), /did not return a quote/);
    assert.throws(() => readPriced({ record: {}, lineItems: [] }), /net amount/);
  });
});

/** A stand-in org that prices every quote as the fixture expects, unless told otherwise. */
function fakeOrg({ priceOf = (quote) => quote.expectedNetAmount, failOn } = {}) {
  const log = [];
  let count = 0;
  const quotes = new Map();
  return {
    log,
    async catalogue() {
      return catalogue;
    },
    async create(body) {
      const number = ++count;
      const quote = fixture.quotes.find(
        (candidate) =>
          candidate.lines.every(
            (line, index) =>
              body.compositeRequest[index + 2]?.body.SBQQ__Quantity__c === line.quantity
          ) && candidate.lines.length === body.compositeRequest.length - 2
      );
      quotes.set(`q${number}`, quote);
      log.push(`create ${quote.name}`);
      return {
        compositeResponse: [
          { referenceId: "account", httpStatusCode: 201, body: { id: `acc${number}` } },
          { referenceId: "quote", httpStatusCode: 201, body: { id: `q${number}` } }
        ]
      };
    },
    async read(quoteId) {
      return { quoteId };
    },
    async calculate(model) {
      const quote = quotes.get(model.quoteId);
      if (quote.name === failOn) throw new Error("the calculator is down");
      return {
        record: { SBQQ__NetAmount__c: priceOf(quote) },
        lineItems: quote.lines.map((line) => ({
          record: { SBQQ__ProductCode__c: line.product, SBQQ__NetTotal__c: line.expectedNetTotal }
        }))
      };
    },
    async remove(body) {
      log.push(`delete ${body.compositeRequest[0].url.split("/").pop()}`);
    }
  };
}

describe("runGolden", () => {
  test("prices every quote, compares it and deletes what it created", async () => {
    const org = fakeOrg();
    const results = await runGolden({ fixture, org });
    assert.equal(results.length, 5);
    assert.ok(results.every((result) => result.passed));
    assert.equal(org.log.filter((entry) => entry.startsWith("delete")).length, 5);
  });

  test("reports a FAIL for a wrong quote total and still deletes", async () => {
    const org = fakeOrg({
      priceOf: (quote) => (quote.expectedNetAmount === 4500 ? 4000 : quote.expectedNetAmount)
    });
    const results = await runGolden({ fixture, org });
    assert.deepEqual(
      results.map((result) => result.passed),
      [true, true, false, true, true]
    );
    assert.equal(org.log.filter((entry) => entry.startsWith("delete")).length, 5);
  });

  test("deletes the quote it created even when the calculator fails", async () => {
    const org = fakeOrg({ failOn: fixture.quotes[1].name });
    await assert.rejects(runGolden({ fixture, org }), /the calculator is down/);
    assert.equal(org.log.filter((entry) => entry.startsWith("delete")).length, 2);
  });
});

describe("formatTable", () => {
  const results = [
    { name: "one", expectedNetAmount: 500, actualNetAmount: 500, passed: true, differences: [] },
    {
      name: "two",
      expectedNetAmount: 4500,
      actualNetAmount: 4000,
      passed: false,
      differences: ["Quote net amount: expected 4500.00, got 4000.00"]
    }
  ];

  test("prints one row per quote with PASS or FAIL, and the differences of a failure", () => {
    const text = formatTable(results);
    assert.match(text, /one\s+500\.00\s+500\.00\s+PASS/);
    assert.match(text, /two\s+4500\.00\s+4000\.00\s+FAIL/);
    assert.match(text, /two: Quote net amount: expected 4500\.00, got 4000\.00/);
  });
});
