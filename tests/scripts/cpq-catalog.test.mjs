// The CPQ catalogue files (data/cpq) and the module that turns them into upsert requests (ADR 0018).
// No org is needed.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { existingKeysQuery, loadPlan, summarise, upsertBody } from "../../scripts/cpq/catalog.mjs";

const root = new URL("../../", import.meta.url);
const folder = fileURLToPath(new URL("data/cpq/", root));
const read = (path) => readFileSync(new URL(path, root), "utf8");

const steps = loadPlan(folder);
const records = (sobject) => steps.find((step) => step.sobject === sobject).records;
const byKey = new Map(steps.flatMap((step) => step.records.map((r) => [r.QTC_Key__c, r])));
const referenced = (record, relationship) => byKey.get(record[relationship]?.QTC_Key__c);

describe("data/cpq", () => {
  test("has the five generic products, each with a USD list price", () => {
    const products = records("Product2");
    assert.deepEqual(products.map((p) => p.Name).sort(), [
      "Ad Campaign Package",
      "Campaign Analytics",
      "Display Ads",
      "Onboarding Service",
      "Sponsored Listings"
    ]);
    const priced = records("PricebookEntry").map((entry) => referenced(entry, "Product2").Name);
    assert.deepEqual(priced.sort(), products.map((p) => p.Name).sort());
    for (const entry of records("PricebookEntry")) assert.equal(typeof entry.UnitPrice, "number");
  });

  test("sells the onboarding service once and the three options as subscriptions", () => {
    const subscriptions = records("Product2")
      .filter((p) => p.SBQQ__SubscriptionPricing__c)
      .map((p) => p.Name);
    assert.deepEqual(subscriptions.sort(), [
      "Campaign Analytics",
      "Display Ads",
      "Sponsored Listings"
    ]);
  });

  test("bundles three options under the package, only the listings required", () => {
    const options = records("SBQQ__ProductOption__c").map((option) => ({
      parent: referenced(option, "SBQQ__ConfiguredSKU__r").Name,
      child: referenced(option, "SBQQ__OptionalSKU__r").Name,
      required: option.SBQQ__Required__c
    }));
    assert.deepEqual(options, [
      { parent: "Ad Campaign Package", child: "Sponsored Listings", required: true },
      { parent: "Ad Campaign Package", child: "Display Ads", required: false },
      { parent: "Ad Campaign Package", child: "Campaign Analytics", required: false }
    ]);
  });

  test("gives sponsored listings volume tiers of 0, 5 and 10 percent", () => {
    const [schedule, ...others] = records("SBQQ__DiscountSchedule__c");
    assert.equal(others.length, 0);
    assert.equal(schedule.SBQQ__Type__c, "Range");
    assert.equal(schedule.SBQQ__DiscountUnit__c, "Percent");
    const listings = records("Product2").find((p) => p.Name === "Sponsored Listings");
    assert.equal(referenced(listings, "SBQQ__DiscountSchedule__r"), schedule);
    // CPQ includes the lower bound of a tier and excludes the upper one.
    assert.deepEqual(
      records("SBQQ__DiscountTier__c").map((tier) => [
        tier.SBQQ__LowerBound__c,
        tier.SBQQ__UpperBound__c,
        tier.SBQQ__Discount__c
      ]),
      [
        [1, 10, 0],
        [10, 50, 5],
        [50, null, 10]
      ]
    );
  });

  test("makes analytics free when the quote also has display ads", () => {
    const [rule, ...others] = records("SBQQ__PriceRule__c");
    assert.equal(others.length, 0);
    assert.equal(rule.SBQQ__Active__c, true);
    assert.equal(rule.SBQQ__ConditionsMet__c, "All");
    const [variable] = records("SBQQ__SummaryVariable__c");
    assert.equal(variable.SBQQ__FilterValue__c, "QTC-DISPLAY-ADS");
    const [line, quote] = records("SBQQ__PriceCondition__c");
    assert.equal(line.SBQQ__Value__c, "QTC-CAMPAIGN-ANALYTICS");
    assert.equal(referenced(quote, "SBQQ__TestedVariable__r"), variable);
    assert.equal(quote.SBQQ__Operator__c, "greater than");
    // Without the type "Custom", CPQ computes the special price again and the 0 is lost.
    const actions = records("SBQQ__PriceAction__c");
    assert.deepEqual(
      actions.map((a) => [a.SBQQ__Order__c, a.SBQQ__Field__c, a.SBQQ__Value__c]),
      [
        [1, "SBQQ__SpecialPriceType__c", "Custom"],
        [2, "SBQQ__SpecialPrice__c", "0"]
      ]
    );
    for (const part of [line, quote, ...actions]) {
      assert.equal(referenced(part, "SBQQ__Rule__r"), rule);
    }
  });

  test("gives every record its own key and refers only to records loaded before it", () => {
    const seen = new Set();
    for (const step of steps) {
      for (const record of step.records) {
        for (const [name, value] of Object.entries(record)) {
          if (name === "Product2" || name.endsWith("__r")) {
            assert.ok(seen.has(value.QTC_Key__c), `${record.QTC_Key__c}.${name}`);
          }
          assert.doesNotMatch(name, /^(Id|Product2Id)$/);
        }
      }
      for (const record of step.records) {
        assert.match(record.QTC_Key__c, /^qtc-[a-z0-9-]+$/);
        assert.ok(!seen.has(record.QTC_Key__c), record.QTC_Key__c);
        seen.add(record.QTC_Key__c);
      }
    }
  });

  test("every file in the folder is part of the plan", () => {
    const files = readdirSync(folder).filter((name) => name !== "plan.json");
    assert.deepEqual(files.sort(), steps.map((step) => step.file).sort());
  });
});

describe("cpq-app", () => {
  const field = (sobject) =>
    `cpq-app/main/default/objects/${sobject}/fields/QTC_Key__c.field-meta.xml`;

  test("has a unique external ID on every loaded object, readable and editable by one set", () => {
    const set = read(
      "cpq-app/main/default/permissionsets/CPQ_Catalog_Admin.permissionset-meta.xml"
    );
    for (const { sobject } of steps) {
      const xml = read(field(sobject));
      assert.match(xml, /<externalId>true<\/externalId>/, sobject);
      assert.match(xml, /<unique>true<\/unique>/, sobject);
      assert.ok(set.includes(`<field>${sobject}.QTC_Key__c</field>`), sobject);
      assert.ok(read("docs/security.md").includes("CPQ_Catalog_Admin"));
      // The main org has no CPQ package, so none of this may be in its source folder.
      assert.ok(!existsSync(new URL(field(sobject).replace("cpq-app", "force-app"), root)));
    }
    assert.ok(
      JSON.parse(read("sfdx-project.json")).packageDirectories.some((d) => d.path === "cpq-app")
    );
  });
});

describe("the access of the user that calculates quotes", () => {
  const set = () =>
    read("cpq-app/main/default/permissionsets/CPQ_Calculation_Rules_Read.permissionset-meta.xml");

  test("reads the price rules and nothing more", () => {
    const objects = [...set().matchAll(/<object>(\w+)<\/object>/g)].map((match) => match[1]);
    assert.deepEqual(objects.sort(), [
      "Product2",
      "SBQQ__LookupQuery__c",
      "SBQQ__PriceAction__c",
      "SBQQ__PriceCondition__c",
      "SBQQ__PriceRule__c",
      "SBQQ__SummaryVariable__c"
    ]);
    assert.doesNotMatch(
      set(),
      /<(allowCreate|allowDelete|allowEdit|modifyAllRecords|editable)>true</
    );
    assert.doesNotMatch(set(), /<(userPermissions|classAccesses)>/);
    assert.ok(read("docs/security.md").includes("CPQ_Calculation_Rules_Read"));
  });
});

describe("scripts/cpq/catalog.mjs", () => {
  const step = {
    sobject: "SBQQ__DiscountTier__c",
    insertOnly: ["SBQQ__Schedule__r"],
    records: [
      { QTC_Key__c: "qtc-a", Name: "A", SBQQ__Schedule__r: { QTC_Key__c: "qtc-s" } },
      { QTC_Key__c: "qtc-b", Name: "B", SBQQ__Schedule__r: { QTC_Key__c: "qtc-s" } }
    ]
  };

  test("asks the org which keys it already has", () => {
    assert.equal(
      existingKeysQuery(step),
      "SELECT QTC_Key__c FROM SBQQ__DiscountTier__c WHERE QTC_Key__c IN ('qtc-a','qtc-b')"
    );
  });

  test("refuses a key that could change the query", () => {
    assert.throws(
      () => existingKeysQuery({ ...step, records: [{ QTC_Key__c: "a') OR Name != ('" }] }),
      /key/
    );
  });

  test("leaves create-only fields out of the records the org already has", () => {
    const body = upsertBody(step, { existingKeys: ["qtc-b"], standardPricebookId: "01s" });
    assert.equal(body.allOrNone, true);
    assert.deepEqual(body.records[0], {
      attributes: { type: "SBQQ__DiscountTier__c" },
      ...step.records[0]
    });
    assert.deepEqual(body.records[1], {
      attributes: { type: "SBQQ__DiscountTier__c" },
      QTC_Key__c: "qtc-b",
      Name: "B"
    });
  });

  test("puts the org's standard price book where a file names it", () => {
    const body = upsertBody(
      { sobject: "PricebookEntry", records: [{ QTC_Key__c: "qtc-p", Pricebook2Id: "@standard" }] },
      { existingKeys: [], standardPricebookId: "01sXYZ" }
    );
    assert.equal(body.records[0].Pricebook2Id, "01sXYZ");
  });

  test("refuses more records than one request takes", () => {
    const many = Array.from({ length: 201 }, (_, i) => ({ QTC_Key__c: `qtc-${i}` }));
    assert.throws(
      () => upsertBody({ sobject: "Product2", records: many }, { existingKeys: [] }),
      /200/
    );
  });

  test("counts what was created and what was updated", () => {
    const answer = [
      { success: true, created: true },
      { success: true, created: false }
    ];
    assert.equal(summarise(step, answer), "SBQQ__DiscountTier__c: 1 created, 1 updated");
  });

  test("fails with the org's reason, naming the record", () => {
    const answer = [
      { success: false, errors: [{ statusCode: "ALL_OR_NONE_OPERATION_ROLLED_BACK" }] },
      { success: false, errors: [{ statusCode: "INVALID_FIELD", message: "No such field" }] }
    ];
    assert.throws(() => summarise(step, answer), /qtc-b: INVALID_FIELD No such field/);
  });

  test("fails when the answer is not one result for each record", () => {
    assert.throws(() => summarise(step, [{ errorCode: "NOT_FOUND" }]), /NOT_FOUND/);
  });
});
