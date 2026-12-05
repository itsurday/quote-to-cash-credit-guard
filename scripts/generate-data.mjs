// Writes the synthetic seed data, the demo event stream and what a replay of it must produce.
//   npm run generate-data
// The same seed gives the same files. Nothing here is real customer data.
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";
import { Faker, en } from "@faker-js/faker";
import { makeCrmRecords, makeCustomers, makeInvoices } from "./demo-data/customers.mjs";
import { makeEvent, makeStream } from "./demo-data/events.mjs";
import { createLedger } from "./demo-data/expected.mjs";

export const SEED = 536;
const ROOT = join(dirname(fileURLToPath(import.meta.url)), "..");
const POLICY_FILE = "force-app/main/default/customMetadata/Credit_Policy.Default.md-meta.xml";

/** The thresholds the org will apply, read from the deployed custom metadata record. */
export function readPolicy(path = join(ROOT, POLICY_FILE)) {
  const xml = readFileSync(path, "utf8");
  const value = (field) => {
    const found = xml.match(new RegExp(`<field>${field}</field>\\s*<value[^>]*>([^<]+)</value>`));
    if (!found) throw new Error(`${path} has no value for ${field}`);
    return Number(found[1]);
  };
  return { watch: value("Watch_Past_Due_Amount__c"), hold: value("Hold_Past_Due_Amount__c") };
}

const text = (value) => `${JSON.stringify(value, null, 2)}\n`;

function seedFiles({ accounts, opportunities, quotes }) {
  const sets = [
    ["Account", accounts],
    ["Opportunity", opportunities],
    ["Quote", quotes]
  ];
  const plan = sets.map(([sobject], i) => ({
    sobject,
    saveRefs: true,
    resolveRefs: i > 0,
    files: [`${sobject}.json`]
  }));
  return [
    ...sets.map(([sobject, records]) => [`data/${sobject}.json`, text({ records })]),
    ["data/plan.json", text(plan)]
  ];
}

// The demo ends by paying the past-due invoice of the showcase customer, which is the first one.
function paymentFor(invoices, events) {
  const [showcase] = invoices;
  const sequences = events
    .filter((event) => event.invoiceNumber === showcase.number)
    .map((event) => event.sequence);
  return [makeEvent(showcase, "PAYMENT_APPLIED", Math.max(...sequences) + 1, 0)];
}

function fixture(name, events, expected) {
  return [
    [`fixtures/${name}.json`, text({ events })],
    [`fixtures/${name}.expected.json`, text(expected)]
  ];
}

/** Every file the generator owns, as a map from repository path to content. */
export function generateFiles({ seed, policy }) {
  const faker = new Faker({ locale: [en] });
  faker.seed(seed);
  const customers = makeCustomers(faker);
  const invoices = makeInvoices(faker, customers);
  const records = makeCrmRecords(faker, customers);
  const events = makeStream(faker, invoices);

  const ledger = createLedger({ policy, customers: customers.map((customer) => customer.id) });
  const demo = { events: ledger.play(events), ...ledger.state() };
  const payment = paymentFor(invoices, events);
  const afterPayment = { events: ledger.play(payment), ...ledger.state() };

  return new Map([
    ...seedFiles(records),
    ...fixture("demo", events, demo),
    ...fixture("demo-payment", payment, afterPayment)
  ]);
}

function main() {
  for (const [path, content] of generateFiles({ seed: SEED, policy: readPolicy() })) {
    mkdirSync(dirname(join(ROOT, path)), { recursive: true });
    writeFileSync(join(ROOT, path), content);
    console.log(`wrote ${path}`);
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main();
}
