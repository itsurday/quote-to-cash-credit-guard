// What the org should hold after a stream of events: the intake and ledger rules of
// docs/ARCHITECTURE.md, stated a second time so a replay has something independent of the org to be
// compared with. Money is added up in cents.

const PAST_DUE = "Past_Due";

const cents = (money) => Math.round(money * 100);
const byKey = (key) => (a, b) => a[key].localeCompare(b[key], "en");

function applyTo(invoice, event) {
  invoice.sequence = event.sequence;
  invoice.openCents = cents(event.openBalance);
  if (invoice.openCents === 0) invoice.status = "Paid";
  else if (event.type === "INVOICE_PAST_DUE") invoice.status = PAST_DUE;
  else if (event.type === "INVOICE_ISSUED" || invoice.status !== PAST_DUE) invoice.status = "Open";
}

function creditStatus(pastDueCents, hold, policy) {
  if (hold) return "Hold";
  if (pastDueCents <= 0) return "Good";
  if (pastDueCents >= cents(policy.hold)) return "Hold";
  return pastDueCents >= cents(policy.watch) ? "Watch" : "Good";
}

/**
 * A ledger that starts empty. `policy` holds the watch and hold thresholds, `customers` the AR
 * customer IDs the org knows.
 */
export function createLedger({ policy, customers }) {
  const known = new Set(customers);
  const stored = new Set();
  const invoices = new Map();
  const holds = new Map();

  // Returns false when the event is out of date.
  function post(event) {
    const invoice = invoices.get(event.invoiceNumber) ?? {
      invoiceNumber: event.invoiceNumber,
      customerId: event.customerId,
      sequence: 0
    };
    if (event.sequence <= invoice.sequence) return false;
    applyTo(invoice, event);
    invoices.set(event.invoiceNumber, invoice);
    if (!holds.has(event.customerId)) holds.set(event.customerId, false);
    if (event.type === "CREDIT_HOLD_SET") holds.set(event.customerId, true);
    if (event.type === "CREDIT_HOLD_RELEASED") holds.set(event.customerId, false);
    return true;
  }

  /** Applies the events in order and reports how each would be answered. */
  function play(events) {
    const summary = { sent: events.length, accepted: 0, duplicate: 0, rejected: [], stale: [] };
    for (const event of events) {
      if (!known.has(event.customerId)) {
        summary.rejected.push(event.eventId);
      } else if (stored.has(event.eventId)) {
        summary.duplicate += 1;
      } else {
        stored.add(event.eventId);
        summary.accepted += 1;
        if (!post(event)) summary.stale.push(event.eventId);
      }
    }
    summary.rejected.sort();
    summary.stale.sort();
    return summary;
  }

  function accountState([customerId, creditHold]) {
    let pastDue = 0;
    for (const invoice of invoices.values()) {
      if (invoice.customerId === customerId && invoice.status === PAST_DUE) {
        pastDue += invoice.openCents;
      }
    }
    return {
      customerId,
      creditStatus: creditStatus(pastDue, creditHold, policy),
      pastDueAmount: pastDue / 100,
      creditHold
    };
  }

  /** Invoices and the accounts that have one, in a fixed order. */
  function state() {
    return {
      invoices: [...invoices.values()]
        .map(({ invoiceNumber, customerId, openCents, status }) => ({
          invoiceNumber,
          customerId,
          openBalance: openCents / 100,
          status
        }))
        .sort(byKey("invoiceNumber")),
      accounts: [...holds].map(accountState).sort(byKey("customerId"))
    };
  }

  return { play, state };
}
