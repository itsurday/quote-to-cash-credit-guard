// The AR simulator against a stand-in for the outbox and the intake.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { main } from "../../tools/replay/ar-sim.mjs";

const answer = (status, body) => ({
  ok: status < 300,
  status,
  json: async () => body,
  text: async () => JSON.stringify(body)
});

function createFakeAr({ keys = ["006AAA1INVOICE_REQUEST"], rejectWith, crashAcks = 0 } = {}) {
  const outbox = new Map(
    keys.map((key) => [
      key,
      { status: "PENDING", payload: { customerId: "AR-D001", amount: 1200.5 } }
    ])
  );
  const invoices = new Map();
  const acks = [];
  let crashes = crashAcks;
  async function fetch(url, options = {}) {
    const { pathname } = new URL(url);
    if (pathname.endsWith("/outbox/ack")) {
      if (crashes > 0) {
        crashes -= 1;
        throw new Error("connection lost");
      }
      const items = JSON.parse(options.body);
      acks.push(...items);
      for (const item of items) outbox.get(item.messageKey).status = item.result;
      return answer(200, {
        results: items.map((item, index) => ({ index, messageKey: item.messageKey }))
      });
    }
    if (pathname.endsWith("/outbox")) {
      const due = [...outbox].filter(([, m]) => m.status !== "SENT");
      return answer(200, {
        messages: due.map(([messageKey, m]) => ({
          messageKey,
          type: "INVOICE_REQUEST",
          payload: m.payload
        }))
      });
    }
    if (pathname.endsWith("/events")) {
      const { events } = JSON.parse(options.body);
      return answer(200, {
        results: events.map((event, index) => {
          if (rejectWith)
            return { index, eventId: event.eventId, status: "REJECTED", reason: rejectWith };
          if (invoices.has(event.eventId))
            return { index, eventId: event.eventId, status: "DUPLICATE" };
          invoices.set(event.eventId, event);
          return { index, eventId: event.eventId, status: "ACCEPTED" };
        })
      });
    }
    return answer(404, {});
  }
  return { fetch, outbox, invoices, acks };
}

async function run(args, ar, extra = {}) {
  const lines = [];
  const status = await main(args, {
    connect: async () => ({ instanceUrl: "https://x.example.com", accessToken: "SECRET" }),
    fetch: ar.fetch,
    pause: async () => {},
    out: (line) => lines.push(line),
    now: () => new Date("2026-12-07T00:00:00Z"),
    ...extra
  });
  return { status, output: lines.join("\n") };
}

describe("tools/replay/ar-sim.mjs", () => {
  test("issues an invoice for a message and acks SENT", async () => {
    const ar = createFakeAr();
    const { status, output } = await run(["--once"], ar);
    assert.equal(status, 0, output);
    const [event] = [...ar.invoices.values()];
    assert.equal(event.type, "INVOICE_ISSUED");
    assert.equal(event.eventId, "006AAA1INVOICE_REQUEST-ISSUED");
    assert.equal(event.customerId, "AR-D001");
    assert.equal(event.sequence, 1);
    assert.equal(event.amount, 1200.5);
    assert.equal(event.openBalance, 1200.5);
    assert.equal(event.dueDate, "2027-01-06");
    assert.match(event.invoiceNumber, /^INV-[A-Z0-9]{10}$/);
    assert.deepEqual(
      ar.acks.map((a) => a.result),
      ["SENT"]
    );
    assert.match(output, /polled\s+1/);
    assert.match(output, /acked SENT\s+1/);
  });

  test("acks FAILED with the reason when the intake rejects the event", async () => {
    const ar = createFakeAr({ rejectWith: "UNKNOWN_CUSTOMER" });
    const { output } = await run(["--once"], ar);
    assert.equal(ar.acks[0].result, "FAILED");
    assert.match(ar.acks[0].error, /UNKNOWN_CUSTOMER/);
    assert.match(output, /acked FAILED\s+1/);
  });

  test("a crash between the event and the ack does not make a second invoice", async () => {
    const ar = createFakeAr({ crashAcks: 1 });
    const first = await run(["--once"], ar);
    assert.equal(first.status, 1);
    assert.equal(ar.invoices.size, 1);
    assert.equal(ar.outbox.get("006AAA1INVOICE_REQUEST").status, "PENDING");
    const second = await run(["--once"], ar);
    assert.equal(second.status, 0, second.output);
    assert.equal(ar.invoices.size, 1);
    assert.equal(ar.outbox.get("006AAA1INVOICE_REQUEST").status, "SENT");
  });

  test("--fail-rate 1 acks FAILED without sending an event", async () => {
    const ar = createFakeAr();
    await run(["--once", "--fail-rate", "1"], ar, { random: () => 0 });
    assert.equal(ar.invoices.size, 0);
    assert.equal(ar.acks[0].result, "FAILED");
  });

  test("refuses a missing mode and a bad fail rate", async () => {
    assert.equal((await run([], createFakeAr())).status, 2);
    assert.equal((await run(["--once", "--fail-rate", "2"], createFakeAr())).status, 2);
  });
});
