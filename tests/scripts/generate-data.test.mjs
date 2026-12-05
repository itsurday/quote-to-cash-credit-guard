// The synthetic data set: the volumes the spec asks for, valid against the published contract, and
// the same files from the same seed.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { generateFiles, readPolicy, SEED } from "../../scripts/generate-data.mjs";

const read = (path) => readFileSync(new URL(`../../${path}`, import.meta.url), "utf8");
const policy = readPolicy();
const files = generateFiles({ seed: SEED, policy });
const json = (path) => JSON.parse(files.get(path));

const accounts = json("data/Account.json").records;
const opportunities = json("data/Opportunity.json").records;
const quotes = json("data/Quote.json").records;
const { events } = json("fixtures/demo.json");
const expected = json("fixtures/demo.expected.json");
const customerIds = new Set(accounts.map((account) => account.AR_Customer_Id__c));

const unique = [...new Map(events.map((event) => [event.eventId, event])).values()];
const unknown = unique.filter((event) => !customerIds.has(event.customerId));
const share = (count) => count / (unique.length - unknown.length);

describe("scripts/generate-data.mjs", () => {
  test("reads the thresholds of the deployed credit policy", () => {
    assert.deepEqual(policy, { watch: 0.01, hold: 10000 });
  });

  test("the same seed gives the same files, byte for byte", () => {
    assert.deepEqual([...generateFiles({ seed: SEED, policy })], [...files]);
  });

  test("another seed gives other data", () => {
    const other = generateFiles({ seed: SEED + 1, policy });
    assert.notEqual(other.get("fixtures/demo.json"), files.get("fixtures/demo.json"));
  });

  test("the committed files are what the generator writes", () => {
    for (const [path, content] of files) {
      assert.equal(read(path), content, `${path} is out of date: run npm run generate-data`);
    }
  });

  test("makes 40 customers, about 150 invoices, and quotes for 15 of the customers", () => {
    assert.equal(accounts.length, 40);
    assert.equal(customerIds.size, 40);
    assert.equal(new Set(accounts.map((account) => account.Name)).size, 40);
    const invoices = expected.invoices.length;
    assert.ok(invoices >= 140 && invoices <= 160, `${invoices} invoices`);
    assert.equal(opportunities.length, 15);
    assert.equal(new Set(opportunities.map((opportunity) => opportunity.AccountId)).size, 15);
    assert.equal(quotes.length, 15);
  });

  // Invoice__c must belong to the integration user, so invoices arrive only as events.
  test("seeds no invoice and no credit field: those come from AR events", () => {
    assert.equal(files.has("data/Invoice__c.json"), false);
    for (const account of accounts) {
      assert.deepEqual(Object.keys(account).sort(), ["AR_Customer_Id__c", "Name", "attributes"]);
    }
  });

  test("the import plan loads parents first and every reference resolves", () => {
    const plan = json("data/plan.json");
    assert.deepEqual(
      plan.map((step) => step.sobject),
      ["Account", "Opportunity", "Quote"]
    );
    const known = new Set();
    for (const step of plan) {
      for (const file of step.files) {
        for (const record of json(`data/${file}`).records) {
          assert.equal(record.attributes.type, step.sobject);
          for (const value of Object.values(record)) {
            if (typeof value === "string" && value.startsWith("@")) {
              assert.ok(known.has(value.slice(1)), value);
            }
          }
          known.add(record.attributes.referenceId);
        }
      }
    }
  });

  test("every event meets the published contract", () => {
    const {
      event: rules,
      identifier,
      money
    } = JSON.parse(read("docs/api/ar-events.schema.json")).$defs;
    for (const event of events) {
      for (const name of rules.required) assert.ok(name in event, `${event.eventId}: ${name}`);
      for (const name of Object.keys(event)) assert.ok(name in rules.properties, name);
      assert.match(event.eventId, new RegExp(rules.properties.eventId.pattern));
      assert.match(event.customerId, new RegExp(identifier.pattern));
      assert.match(event.invoiceNumber, new RegExp(identifier.pattern));
      assert.ok(rules.properties.type.enum.includes(event.type), event.type);
      assert.ok(Number.isInteger(event.sequence) && event.sequence >= 1);
      for (const name of ["openBalance", "amount"].filter((key) => key in event)) {
        assert.ok(event[name] >= 0 && event[name] <= money.maximum);
        assert.equal(Math.round(event[name] * 100) / 100, event[name]);
      }
      if (event.type === "INVOICE_ISSUED") {
        assert.match(event.dueDate, /^\d{4}-\d{2}-\d{2}$/);
        assert.ok(event.amount > 0);
      }
    }
  });

  test("repeats an event exactly when it duplicates it", () => {
    const first = new Map();
    for (const event of events) {
      if (first.has(event.eventId)) assert.deepEqual(event, first.get(event.eventId));
      else first.set(event.eventId, event);
    }
  });

  test("has about 10% duplicates, about 5% out-of-order pairs and 2 unknown customers", () => {
    const duplicates = events.length - unique.length;
    assert.ok(share(duplicates) >= 0.08 && share(duplicates) <= 0.12, `${duplicates} duplicates`);
    const stale = expected.events.stale.length;
    assert.ok(share(stale) >= 0.04 && share(stale) <= 0.06, `${stale} out-of-order pairs`);
    assert.equal(unknown.length, 2);
    assert.deepEqual(expected.events.rejected, unknown.map((event) => event.eventId).sort());
  });

  test("states what the first replay must answer", () => {
    assert.equal(expected.events.sent, events.length);
    assert.equal(expected.events.accepted, unique.length - unknown.length);
    assert.equal(expected.events.duplicate, events.length - unique.length);
  });

  test("needs more than one batch of 200", () => {
    assert.ok(events.length > 200 && events.length <= 600, `${events.length} events`);
  });

  test("covers every credit status, paid and past-due invoices and a released hold", () => {
    const statuses = (list, key) => new Set(list.map((item) => item[key]));
    assert.deepEqual([...statuses(expected.accounts, "creditStatus")].sort(), [
      "Good",
      "Hold",
      "Watch"
    ]);
    assert.deepEqual([...statuses(expected.invoices, "status")].sort(), [
      "Open",
      "Paid",
      "Past_Due"
    ]);
    assert.ok(expected.accounts.some((account) => account.creditHold));
    assert.ok(events.some((event) => event.type === "CREDIT_HOLD_RELEASED"));
    assert.equal(expected.accounts.length, 40);
  });

  // The demo opens on this customer: on Hold, with a quote, and one past-due invoice to pay.
  test("the showcase customer is on Hold with one past-due invoice and a quote", () => {
    const [showcase] = accounts;
    assert.equal(showcase.AR_Customer_Id__c, "AR-D001");
    const state = expected.accounts.find((account) => account.customerId === "AR-D001");
    assert.equal(state.creditStatus, "Hold");
    assert.equal(state.creditHold, false);
    const pastDue = expected.invoices.filter(
      (invoice) => invoice.customerId === "AR-D001" && invoice.status === "Past_Due"
    );
    assert.equal(pastDue.length, 1);
    assert.equal(opportunities[0].AccountId, `@${showcase.attributes.referenceId}`);
  });

  test("the demo payment pays that invoice and returns the customer to Good", () => {
    const payment = json("fixtures/demo-payment.json").events;
    const after = json("fixtures/demo-payment.expected.json");
    assert.equal(payment.length, 1);
    assert.equal(payment[0].type, "PAYMENT_APPLIED");
    assert.equal(payment[0].openBalance, 0);
    assert.deepEqual(after.events, { sent: 1, accepted: 1, duplicate: 0, rejected: [], stale: [] });
    const paid = after.invoices.find((item) => item.invoiceNumber === payment[0].invoiceNumber);
    assert.equal(paid.status, "Paid");
    assert.equal(
      after.accounts.find((account) => account.customerId === "AR-D001").creditStatus,
      "Good"
    );
  });
});
