// The model that computes fixtures/*.expected.json. Each case is a rule from the architecture
// document ("What an event does to the ledger", "Intake answers"), worked out by hand.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { createLedger } from "../../scripts/demo-data/expected.mjs";

const policy = { watch: 0.01, hold: 10000 };

const event = (eventId, type, sequence, openBalance, extra = {}) => ({
  eventId,
  type,
  customerId: "C-1",
  invoiceNumber: "INV-1",
  sequence,
  openBalance,
  ...(type === "INVOICE_ISSUED" ? { amount: openBalance, dueDate: "2026-11-15" } : {}),
  ...extra
});

function run(events, ledger = createLedger({ policy, customers: ["C-1"] })) {
  const summary = ledger.play(events);
  const { invoices, accounts } = ledger.state();
  return { summary, invoice: invoices[0], account: accounts[0], invoices, accounts, ledger };
}

describe("expected ledger state", () => {
  test("an issued invoice is open and the customer is good", () => {
    const { invoice, account } = run([event("e1", "INVOICE_ISSUED", 1, 500)]);
    assert.deepEqual(invoice, {
      invoiceNumber: "INV-1",
      customerId: "C-1",
      openBalance: 500,
      status: "Open"
    });
    assert.deepEqual(account, {
      customerId: "C-1",
      creditStatus: "Good",
      pastDueAmount: 0,
      creditHold: false
    });
  });

  test("a part payment leaves a past-due invoice past due", () => {
    const { invoice, account } = run([
      event("e1", "INVOICE_PAST_DUE", 1, 500),
      event("e2", "PAYMENT_APPLIED", 2, 200)
    ]);
    assert.equal(invoice.status, "Past_Due");
    assert.equal(account.pastDueAmount, 200);
    assert.equal(account.creditStatus, "Watch");
  });

  test("a payment that arrives before the older past-due notice leaves the invoice paid", () => {
    const { summary, invoice, account } = run([
      event("e1", "INVOICE_ISSUED", 1, 500),
      event("e3", "PAYMENT_APPLIED", 3, 0),
      event("e2", "INVOICE_PAST_DUE", 2, 500)
    ]);
    assert.deepEqual(summary.stale, ["e2"]);
    assert.equal(invoice.status, "Paid");
    assert.equal(account.creditStatus, "Good");
  });

  test("a repeated event is a duplicate and changes nothing", () => {
    const first = event("e1", "INVOICE_PAST_DUE", 1, 500);
    const { summary, account } = run([first, first]);
    assert.equal(summary.accepted, 1);
    assert.equal(summary.duplicate, 1);
    assert.equal(account.pastDueAmount, 500);
  });

  test("an event for an unknown customer is rejected, every time it is sent", () => {
    const unknown = event("e1", "INVOICE_ISSUED", 1, 500, { customerId: "NOBODY" });
    const { summary, invoices, ledger } = run([unknown]);
    assert.deepEqual(summary.rejected, ["e1"]);
    assert.deepEqual(invoices, []);
    assert.deepEqual(ledger.play([unknown]).rejected, ["e1"]);
  });

  test("playing a stream again only produces duplicates", () => {
    const events = [
      event("e1", "INVOICE_PAST_DUE", 1, 500),
      event("e2", "PAYMENT_APPLIED", 2, 100)
    ];
    const { ledger, account } = run(events);
    const again = ledger.play(events);
    assert.deepEqual(again, { sent: 2, accepted: 0, duplicate: 2, rejected: [], stale: [] });
    assert.deepEqual(ledger.state().accounts[0], account);
  });

  test("the past-due total reaching the hold threshold puts the account on hold", () => {
    const { account } = run([
      event("e1", "INVOICE_PAST_DUE", 1, 6000.1),
      event("e2", "INVOICE_PAST_DUE", 1, 3999.9, { invoiceNumber: "INV-2" })
    ]);
    assert.equal(account.pastDueAmount, 10000);
    assert.equal(account.creditStatus, "Hold");
  });

  test("a hold flag holds a customer who owes nothing past due, until it is released", () => {
    const held = run([event("e1", "CREDIT_HOLD_SET", 1, 500)]);
    assert.equal(held.account.creditHold, true);
    assert.equal(held.account.creditStatus, "Hold");
    held.ledger.play([event("e2", "CREDIT_HOLD_RELEASED", 2, 500)]);
    assert.equal(held.ledger.state().accounts[0].creditStatus, "Good");
  });

  test("a stale hold event does not set the flag", () => {
    const { account } = run([
      event("e2", "PAYMENT_APPLIED", 2, 100),
      event("e1", "CREDIT_HOLD_SET", 1, 500)
    ]);
    assert.equal(account.creditHold, false);
  });

  test("an open balance of 0 always means paid", () => {
    assert.equal(run([event("e1", "INVOICE_PAST_DUE", 1, 0)]).invoice.status, "Paid");
  });
});
