// What a replay should have produced against what it did. No input or output: only the rules.
// `answers` are the intake results, `stored` maps an event ID to its AR_Event__c status and reason,
// and `state` holds the invoices and accounts read back from the org.

const ANSWERS = ["ACCEPTED", "DUPLICATE", "REJECTED"];
const OUTCOMES = ["APPLIED", "STALE", "FAILED"];
const LABEL_WIDTH = 12;

const cents = (money) => Math.round(money * 100);

/** The events the org holds: everything it accepted, now or on an earlier run. */
export function storedIds(answers) {
  return [
    ...new Set(
      answers.filter((answer) => answer.status !== "REJECTED").map((answer) => answer.eventId)
    )
  ];
}

function rejectionDifferences(expected, answers) {
  const rejected = new Set(
    answers.filter((answer) => answer.status === "REJECTED").map((answer) => answer.eventId)
  );
  const wanted = new Set(expected.events.rejected);
  return [
    ...[...rejected]
      .filter((id) => !wanted.has(id))
      .map((id) => `Event ${id}: rejected, but not expected to be`),
    ...[...wanted]
      .filter((id) => !rejected.has(id))
      .map((id) => `Event ${id}: expected to be rejected, was not`)
  ];
}

function ledgerDifferences(expected, answers, stored) {
  const found = [];
  const stale = new Set(expected.events.stale);
  const ids = storedIds(answers);
  for (const id of ids) {
    const event = stored.get(id);
    if (!event) found.push(`Event ${id}: stored by the org, but not readable`);
    else if (event.status === "FAILED") found.push(`Event ${id}: FAILED (${event.reason})`);
    else if (event.status === "ACCEPTED") {
      found.push(`Event ${id}: still waiting for the subscriber`);
    }
  }
  for (const id of ids) {
    const status = stored.get(id)?.status;
    if (!status) continue;
    if (stale.has(id) && status !== "STALE") {
      found.push(`Event ${id}: expected to be STALE, is ${status}`);
    } else if (!stale.has(id) && status === "STALE") {
      found.push(`Event ${id}: STALE, but not expected to be`);
    }
  }
  return found;
}

function recordDifferences(label, key, fields, expected, actual) {
  const byKey = new Map(actual.map((record) => [record[key], record]));
  return expected.flatMap((wanted) => {
    const name = `${label} ${wanted[key]}`;
    const record = byKey.get(wanted[key]);
    if (!record) return [`${name}: not in the org`];
    return fields
      .filter(([field, normalise]) => normalise(record[field]) !== normalise(wanted[field]))
      .map(([field]) => `${name}: ${field} is ${record[field]}, expected ${wanted[field]}`);
  });
}

const same = (value) => value;

/** Every way the org differs from the expected file, as sentences. Empty means it matches. */
export function findDifferences({ expected, answers, stored, state }) {
  return [
    ...rejectionDifferences(expected, answers),
    ...ledgerDifferences(expected, answers, stored),
    ...recordDifferences(
      "Invoice",
      "invoiceNumber",
      [
        ["openBalance", cents],
        ["status", same],
        ["customerId", same]
      ],
      expected.invoices,
      state.invoices
    ),
    ...recordDifferences(
      "Account",
      "customerId",
      [
        ["creditStatus", same],
        ["pastDueAmount", cents],
        ["creditHold", same]
      ],
      expected.accounts,
      state.accounts
    )
  ];
}

const row = (label, value) => `  ${label.padEnd(LABEL_WIDTH)}${value}`;

/** The counts by intake answer and ledger outcome, then every stale, failed and rejected event. */
export function formatSummary({ answers, stored }) {
  const events = [...stored].map(([eventId, event]) => ({ eventId, ...event }));
  const count = (list, status) => list.filter((item) => item.status === status).length;
  const reasons = [
    ...events
      .filter((event) => event.status === "STALE" || event.status === "FAILED")
      .map((event) => row(event.status, `${event.eventId}  ${event.reason ?? ""}`)),
    ...answers
      .filter((answer) => answer.status === "REJECTED")
      .map((answer) =>
        row("REJECTED", `${answer.eventId}  ${answer.reason}: ${answer.detail ?? ""}`)
      )
  ];
  return [
    "Intake answers",
    ...ANSWERS.map((status) => row(status, count(answers, status))),
    "Ledger outcome of the stored events",
    ...OUTCOMES.map((status) => row(status, count(events, status))),
    ...(reasons.length > 0 ? ["Not applied", ...reasons] : []),
    ""
  ].join("\n");
}
