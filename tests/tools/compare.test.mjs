import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { findDifferences, formatSummary } from "../../tools/replay/compare.mjs";

const expected = {
  events: { sent: 4, accepted: 2, duplicate: 1, rejected: ["e9"], stale: ["e2"] },
  invoices: [{ invoiceNumber: "INV-1", customerId: "C-1", openBalance: 0.3, status: "Past_Due" }],
  accounts: [{ customerId: "C-1", creditStatus: "Watch", pastDueAmount: 0.3, creditHold: false }]
};

function actual() {
  return {
    answers: [
      { eventId: "e1", status: "ACCEPTED" },
      { eventId: "e2", status: "ACCEPTED" },
      { eventId: "e1", status: "DUPLICATE" },
      { eventId: "e9", status: "REJECTED", reason: "UNKNOWN_CUSTOMER", detail: "No customer" }
    ],
    stored: new Map([
      ["e1", { status: "APPLIED" }],
      ["e2", { status: "STALE", reason: "sequence 1 is not above the applied sequence 2" }]
    ]),
    state: structuredClone({ invoices: expected.invoices, accounts: expected.accounts })
  };
}

const differences = (change = () => {}) => {
  const found = actual();
  change(found);
  return findDifferences({ expected, ...found });
};

describe("tools/replay/compare.mjs", () => {
  test("finds nothing when the org matches", () => {
    assert.deepEqual(differences(), []);
  });

  test("accepts a second run, where everything stored is a duplicate", () => {
    assert.deepEqual(
      differences(({ answers }) => {
        for (const item of answers.slice(0, 2)) item.status = "DUPLICATE";
      }),
      []
    );
  });

  test("compares money in cents, not as floating point", () => {
    assert.deepEqual(
      differences(({ state }) => (state.invoices[0].openBalance = 0.1 + 0.2)),
      []
    );
  });

  test("reports a wrong balance, status and customer of an invoice", () => {
    const found = differences(({ state }) =>
      Object.assign(state.invoices[0], { openBalance: 0.31, status: "Open", customerId: "C-2" })
    );
    assert.deepEqual(found, [
      "Invoice INV-1: openBalance is 0.31, expected 0.3",
      "Invoice INV-1: status is Open, expected Past_Due",
      "Invoice INV-1: customerId is C-2, expected C-1"
    ]);
  });

  test("reports a missing invoice and a wrong account", () => {
    const found = differences(({ state }) => {
      state.invoices = [];
      Object.assign(state.accounts[0], {
        creditStatus: "Good",
        pastDueAmount: 0,
        creditHold: true
      });
    });
    assert.deepEqual(found, [
      "Invoice INV-1: not in the org",
      "Account C-1: creditStatus is Good, expected Watch",
      "Account C-1: pastDueAmount is 0, expected 0.3",
      "Account C-1: creditHold is true, expected false"
    ]);
  });

  test("reports events that were rejected, or not rejected, against expectation", () => {
    const found = differences(({ answers }) => {
      answers[0] = { eventId: "e1", status: "REJECTED", reason: "INVALID_PAYLOAD" };
      answers[3] = { eventId: "e9", status: "DUPLICATE" };
    });
    assert.ok(found.includes("Event e1: rejected, but not expected to be"), found.join("\n"));
    assert.ok(found.includes("Event e9: expected to be rejected, was not"), found.join("\n"));
  });

  test("reports events that are stale against expectation, failed or still waiting", () => {
    const found = differences(({ stored }) => {
      stored.set("e1", { status: "FAILED", reason: "INVOICE_NOT_SAVED: x" });
      stored.set("e2", { status: "ACCEPTED" });
    });
    assert.deepEqual(found, [
      "Event e1: FAILED (INVOICE_NOT_SAVED: x)",
      "Event e2: still waiting for the subscriber",
      "Event e2: expected to be STALE, is ACCEPTED"
    ]);
  });

  test("reports an accepted event that cannot be read back", () => {
    const found = differences(({ stored }) => stored.delete("e1"));
    assert.deepEqual(found, ["Event e1: stored by the org, but not readable"]);
  });

  test("summarises the answers, the ledger and the reasons", () => {
    const text = formatSummary(actual());
    assert.match(text, /ACCEPTED\s+2\n/);
    assert.match(text, /DUPLICATE\s+1\n/);
    assert.match(text, /STALE\s+1\n/);
    assert.match(text, /REJECTED\s+1\n/);
    assert.match(text, /APPLIED\s+1\n/);
    assert.match(text, /STALE\s+e2\s+sequence 1 is not above/);
    assert.match(text, /REJECTED\s+e9\s+UNKNOWN_CUSTOMER: No customer/);
  });
});
