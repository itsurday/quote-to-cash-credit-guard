// Plays a fixture into the org the way the AR platform would, then reads back what came of it.
import { storedIds } from "./compare.mjs";
import { soqlList } from "./salesforce.mjs";

export const BATCH_SIZE = 200;
// Keeps each query's address well inside the platform's limit.
const QUERY_SIZE = 100;
// The subscriber is asynchronous; it normally finishes within seconds.
const WAIT_ATTEMPTS = 60;
const WAIT_PAUSE_MS = 3_000;

function chunks(list, size) {
  return Array.from({ length: Math.ceil(list.length / size) }, (_, i) =>
    list.slice(i * size, (i + 1) * size)
  );
}

async function queryIn(client, values, soql) {
  const records = [];
  for (const group of chunks(values, QUERY_SIZE)) {
    records.push(...(await client.query(soql(soqlList(group)))));
  }
  return records;
}

/** Posts the events in order, one batch at a time, and returns their answers in the same order. */
export async function sendEvents(client, events, out) {
  const batches = chunks(events, BATCH_SIZE);
  const answers = [];
  for (const [i, batch] of batches.entries()) {
    const results = await client.postEvents(batch);
    answers.push(...results.map((result) => ({ ...result, eventId: batch[result.index].eventId })));
    out(`Sent batch ${i + 1} of ${batches.length}: ${batch.length} events`);
  }
  return answers;
}

/**
 * Reads the stored events until the subscriber has finished all of them, or until it has had long
 * enough. Returns a map from event ID to status and reason.
 */
export async function waitForLedger(client, answers, { out, pause }) {
  const stored = new Map();
  let pending = storedIds(answers);
  for (let attempt = 1; pending.length > 0 && attempt <= WAIT_ATTEMPTS; attempt++) {
    if (attempt > 1) {
      out(`Waiting for the subscriber: ${pending.length} events to go`);
      await pause(WAIT_PAUSE_MS);
    }
    const rows = await queryIn(
      client,
      pending,
      (list) =>
        `SELECT Event_Key__c, Status__c, Reason__c FROM AR_Event__c WHERE Event_Key__c IN (${list})`
    );
    for (const row of rows) {
      stored.set(row.Event_Key__c, { status: row.Status__c, reason: row.Reason__c });
    }
    pending = pending.filter((id) => {
      const status = stored.get(id)?.status;
      return !status || status === "ACCEPTED";
    });
  }
  return stored;
}

/** The invoices and accounts the expected file names, as the org holds them now. */
export async function readState(client, expected) {
  const invoices = await queryIn(
    client,
    expected.invoices.map((invoice) => invoice.invoiceNumber),
    (list) =>
      "SELECT Invoice_Number__c, Open_Balance__c, Status__c, Account__r.AR_Customer_Id__c " +
      `FROM Invoice__c WHERE Invoice_Number__c IN (${list})`
  );
  const accounts = await queryIn(
    client,
    expected.accounts.map((account) => account.customerId),
    (list) =>
      "SELECT AR_Customer_Id__c, Credit_Status__c, Past_Due_Amount__c, Credit_Hold__c " +
      `FROM Account WHERE AR_Customer_Id__c IN (${list})`
  );
  return {
    invoices: invoices.map((record) => ({
      invoiceNumber: record.Invoice_Number__c,
      customerId: record.Account__r?.AR_Customer_Id__c,
      openBalance: record.Open_Balance__c,
      status: record.Status__c
    })),
    accounts: accounts.map((record) => ({
      customerId: record.AR_Customer_Id__c,
      creditStatus: record.Credit_Status__c,
      pastDueAmount: record.Past_Due_Amount__c,
      creditHold: record.Credit_Hold__c
    }))
  };
}
