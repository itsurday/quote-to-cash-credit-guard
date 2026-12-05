// Turns the invoices into the event stream an AR platform might send: mostly in order, with some
// repeats, some neighbours swapped and two events for customers the CRM does not know.

const DUPLICATE_SHARE = 0.1;
const OUT_OF_ORDER_SHARE = 0.05;
// Both end at a balance of 0, so swapping their last two events leaves the invoice paid either way.
const SWAPPABLE = ["paidAfterDue", "paidInTwo"];
const DAY = 24 * 60 * 60 * 1000;
const FIRST_OVERDUE = Date.UTC(2026, 10, 1);
const FIRST_UPCOMING = Date.UTC(2026, 11, 15);

// What follows the invoice being issued, as [type, share of the amount still open].
const AFTER_ISSUE = {
  open: [],
  paid: [["PAYMENT_APPLIED", 0]],
  partPaid: [["PAYMENT_APPLIED", 0.4]],
  paidAfterDue: [
    ["INVOICE_PAST_DUE", 1],
    ["PAYMENT_APPLIED", 0]
  ],
  paidInTwo: [
    ["PAYMENT_APPLIED", 0.5],
    ["PAYMENT_APPLIED", 0]
  ],
  pastDue: [["INVOICE_PAST_DUE", 1]],
  pastDuePartPaid: [
    ["INVOICE_PAST_DUE", 1],
    ["PAYMENT_APPLIED", 0.6]
  ]
};

export function makeEvent(invoice, type, sequence, openCents, extra = {}) {
  return {
    eventId: `demo-${invoice.number}-${sequence}`,
    type,
    customerId: invoice.customerId,
    invoiceNumber: invoice.number,
    sequence,
    openBalance: openCents / 100,
    ...extra
  };
}

function dueDate(faker, plan) {
  const first =
    plan.startsWith("pastDue") || plan === "paidAfterDue" ? FIRST_OVERDUE : FIRST_UPCOMING;
  const day = faker.number.int({ min: 0, max: 24 });
  return new Date(first + day * DAY).toISOString().slice(0, 10);
}

function lifeOf(faker, invoice) {
  const issued = makeEvent(invoice, "INVOICE_ISSUED", 1, invoice.cents, {
    amount: invoice.cents / 100,
    dueDate: dueDate(faker, invoice.plan)
  });
  const events = [issued];
  let open = invoice.cents;
  for (const [type, share] of AFTER_ISSUE[invoice.plan]) {
    open = Math.round(invoice.cents * share);
    events.push(makeEvent(invoice, type, events.length + 1, open));
  }
  for (const type of invoice.hold ?? []) {
    events.push(makeEvent(invoice, type, events.length + 1, open));
  }
  return events;
}

// Mixes the invoices' events while each invoice keeps its own order.
function interleave(faker, lives) {
  const waiting = lives.map((events) => [...events]);
  const stream = [];
  while (waiting.length > 0) {
    const pick = faker.number.int({ min: 0, max: waiting.length - 1 });
    stream.push(waiting[pick].shift());
    if (waiting[pick].length === 0) waiting.splice(pick, 1);
  }
  return stream;
}

function swapSome(faker, stream, invoices, lives, count) {
  const candidates = lives.filter((_, i) => SWAPPABLE.includes(invoices[i].plan));
  for (const [, second, third] of faker.helpers.arrayElements(candidates, count)) {
    const a = stream.indexOf(second);
    const b = stream.indexOf(third);
    [stream[a], stream[b]] = [third, second];
  }
}

// A repeat arrives some time after the original, as a sender's retry would.
function repeatSome(faker, stream, count) {
  for (const original of faker.helpers.arrayElements([...stream], count)) {
    const after = stream.indexOf(original) + 1;
    stream.splice(faker.number.int({ min: after, max: stream.length }), 0, { ...original });
  }
}

function addUnknownCustomers(stream) {
  [1, 3].forEach((quarter, i) => {
    const invoice = { number: `INV-X00${i + 1}`, customerId: `AR-X00${i + 1}` };
    const event = makeEvent(invoice, "INVOICE_ISSUED", 1, 100_000, {
      amount: 1000,
      dueDate: "2026-12-31"
    });
    stream.splice(Math.floor((stream.length * quarter) / 4), 0, event);
  });
}

export function makeStream(faker, invoices) {
  const lives = invoices.map((invoice) => lifeOf(faker, invoice));
  const stream = interleave(faker, lives);
  const total = stream.length;
  swapSome(faker, stream, invoices, lives, Math.round(total * OUT_OF_ORDER_SHARE));
  repeatSome(faker, stream, Math.round(total * DUPLICATE_SHARE));
  addUnknownCustomers(stream);
  return stream;
}
