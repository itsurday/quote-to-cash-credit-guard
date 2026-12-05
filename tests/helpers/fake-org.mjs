// A stand-in for the org's REST API: the endpoint, SOQL and SOSL as far as the replay CLI uses
// them. It keeps its records in memory, so a stream can be replayed against it twice.
import { createLedger } from "../../scripts/demo-data/expected.mjs";

const policy = { watch: 0.01, hold: 10000 };

const answer = (status, body) => ({
  ok: status < 300,
  status,
  json: async () => body,
  text: async () => JSON.stringify(body)
});

const named = (soql, value) => soql.includes(`'${value}'`);

/**
 * `unavailable`: how many posts answer 503 first. `waiting`: how many status queries still show the
 * events as ACCEPTED. `pageSize`: records per query page.
 */
export function createFakeOrg({ customers, unavailable = 0, waiting = 0, pageSize = 50 }) {
  const ledger = createLedger({ policy, customers });
  const events = new Map();
  const calls = [];
  const pages = [];
  let refusals = unavailable;
  let delay = waiting;

  function receive(batch) {
    return batch.map((event, index) => {
      const base = { index, eventId: event.eventId };
      const { rejected, duplicate, stale } = ledger.play([event]);
      if (rejected.length > 0) {
        return { ...base, status: "REJECTED", reason: "UNKNOWN_CUSTOMER", detail: "No customer" };
      }
      if (duplicate > 0) return { ...base, status: "DUPLICATE" };
      events.set(event.eventId, {
        Event_Key__c: event.eventId,
        Status__c: stale.length > 0 ? "STALE" : "APPLIED",
        Reason__c: stale.length > 0 ? "sequence is not above the applied sequence" : null
      });
      return { ...base, status: "ACCEPTED" };
    });
  }

  function select(soql) {
    const { invoices, accounts } = ledger.state();
    if (soql.includes("FROM AR_Event__c")) {
      const found = [...events.values()].filter((row) => named(soql, row.Event_Key__c));
      if (delay > 0) {
        delay -= 1;
        return found.map((row) => ({ ...row, Status__c: "ACCEPTED", Reason__c: null }));
      }
      return found;
    }
    if (soql.includes("FROM Invoice__c")) {
      return invoices
        .filter((invoice) => named(soql, invoice.invoiceNumber))
        .map((invoice) => ({
          Invoice_Number__c: invoice.invoiceNumber,
          Open_Balance__c: invoice.openBalance,
          Status__c: invoice.status,
          Account__r: { AR_Customer_Id__c: invoice.customerId }
        }));
    }
    return accounts
      .filter((account) => named(soql, account.customerId))
      .map((account) => ({
        AR_Customer_Id__c: account.customerId,
        Credit_Status__c: account.creditStatus,
        Past_Due_Amount__c: account.pastDueAmount,
        Credit_Hold__c: account.creditHold
      }));
  }

  function page(records) {
    const first = records.slice(0, pageSize);
    const rest = records.slice(pageSize);
    if (rest.length === 0) return { done: true, records: first };
    pages.push(rest);
    return { done: false, records: first, nextRecordsUrl: `/page/${pages.length - 1}` };
  }

  async function fetch(url, options = {}) {
    const { pathname, searchParams } = new URL(url);
    calls.push({ method: options.method ?? "GET", url, options });
    if (pathname === "/services/apexrest/ar/v1/events") {
      if (refusals > 0) {
        refusals -= 1;
        return answer(503, { error: "STORAGE_FAILED" });
      }
      return answer(200, { results: receive(JSON.parse(options.body).events) });
    }
    if (pathname.endsWith("/query")) return answer(200, page(select(searchParams.get("q"))));
    if (pathname.startsWith("/page/")) return answer(200, page(pages[pathname.split("/")[2]]));
    if (pathname.endsWith("/search")) {
      return answer(200, {
        searchRecords: [{ AR_Customer_Id__c: "AR-D001", Name: "Sample", Credit_Status__c: "Hold" }]
      });
    }
    return answer(404, [{ errorCode: "NOT_FOUND" }]);
  }

  return { fetch, calls, events };
}
