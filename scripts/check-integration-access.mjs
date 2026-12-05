// Signs in to the scratch org as the integration user and checks what it can really do, on
// committed records, which Apex tests cannot: the OAuth app, the licence and the sharing rule.
//   node scripts/check-integration-access.mjs
// Run scripts/setup.sh first. ORG_ALIAS selects the org the admin steps use.
import { execFileSync } from "node:child_process";
import { pathToFileURL } from "node:url";
import { readConnection, requestToken } from "../tools/replay/auth.mjs";

const API = "/services/data/v68.0";
const ORG_ALIAS = process.env.ORG_ALIAS || "quote-to-cash-credit-guard";
const CREDIT_FIELDS = ["Credit_Hold__c", "Credit_Status__c", "Past_Due_Amount__c"];
// A new OAuth app can take some minutes to accept logins.
const LOGIN_ATTEMPTS = 20;
const LOGIN_PAUSE_MS = 30_000;
const SHARE_ATTEMPTS = 12;
const SHARE_PAUSE_MS = 5_000;
// The subscriber is asynchronous; it normally runs within seconds.
const DELIVERY_ATTEMPTS = 24;
const DELIVERY_PAUSE_MS = 5_000;

export function findAccessProblems({ event, account }) {
  const problems = [];
  if (!event.createable) problems.push("Cannot create AR_Event__c");
  if (event.deletable) problems.push("Can delete AR_Event__c");
  if (account.createable) problems.push("Can create Account");
  if (account.deletable) problems.push("Can delete Account");

  const editable = account.fields.filter((f) => f.custom && f.updateable).map((f) => f.name);
  for (const name of CREDIT_FIELDS) {
    if (!editable.includes(name)) problems.push(`Cannot edit Account.${name}`);
  }
  for (const name of editable) {
    if (!CREDIT_FIELDS.includes(name)) problems.push(`Can edit Account.${name}`);
  }
  return problems;
}

// A new event must be accepted once, and answered DUPLICATE when it is sent again.
export function findIntakeProblems(first, second) {
  const expectations = [
    ["first post", "ACCEPTED", first],
    ["second post", "DUPLICATE", second]
  ];
  return expectations.flatMap(([label, expected, answer]) => {
    const result = answer.results[0];
    if (result.status === expected) return [];
    const reason = result.reason ? ` (${result.reason})` : "";
    return [`Intake, ${label}: expected ${expected}, got ${result.status}${reason}`];
  });
}

// The posted event must have been applied by the subscriber, running as the integration user.
export function findProcessingProblems({ event, invoices, integrationUser }) {
  const problems = [];
  if (event.Status__c !== "APPLIED") {
    const reason = event.Reason__c ? ` (${event.Reason__c})` : "";
    problems.push(`The event ended as ${event.Status__c}, not APPLIED${reason}`);
  }
  if (invoices.length !== 1) {
    problems.push(`Expected 1 invoice for the event, found ${invoices.length}`);
    return problems;
  }
  const creator = invoices[0].CreatedBy.Username;
  if (creator !== integrationUser) {
    problems.push(`The subscriber ran as ${creator}, not as the integration user`);
  }
  return problems;
}

// The Flows must have done their work on the case of one invoice: opened it, or closed it again.
export function findCaseProblems({ expected, cases, milestones, integrationUser }) {
  if (cases.length !== 1) return [`Expected 1 case for the invoice, found ${cases.length}`];
  const [found] = cases;
  const problems = [];
  if (milestones.length !== 2) {
    problems.push(`Expected 2 milestones on the case, found ${milestones.length}`);
  }
  const waiting = milestones.filter((milestone) => !milestone.CompletionDate).length;
  if (expected === "closed") {
    if (!found.IsClosed) problems.push("The case is still open after payment");
    if (waiting > 0) problems.push(`${waiting} milestone(s) not completed after payment`);
    return problems;
  }
  if (found.IsClosed) problems.push("The case is already closed");
  if (waiting !== milestones.length) problems.push("A milestone is already completed");
  if (found.Owner.Type !== "Queue" || found.Owner.Name !== "Collections") {
    problems.push(`The case belongs to ${found.Owner.Name}, not to the Collections queue`);
  }
  if (!found.EntitlementId) problems.push("The case has no entitlement");
  if (found.CreatedBy.Username !== integrationUser) {
    problems.push(`The case was created by ${found.CreatedBy.Username}, not the integration user`);
  }
  return problems;
}

const pause = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds));

async function retry(attempts, milliseconds, label, action) {
  for (let attempt = 1; ; attempt++) {
    try {
      return await action();
    } catch (error) {
      if (attempt >= attempts) throw error;
      console.log(`${label}: ${error.message} (attempt ${attempt} of ${attempts})`);
      await pause(milliseconds);
    }
  }
}

// On Windows `sf` is a .cmd file, so a shell must start it. The rest of each command is fixed text
// and record IDs returned by the org; the alias comes from the environment, so it is checked.
export function adminCommand(command, alias) {
  if (!/^[\w.@-]+$/.test(alias)) throw new Error(`Not a usable org alias: ${alias}`);
  return `sf ${command} --target-org "${alias}" --json`;
}

// Admin steps (create and remove the probe records) run through the CLI.
function sf(command) {
  const output = execFileSync(adminCommand(command, ORG_ALIAS), { encoding: "utf8", shell: true });
  return JSON.parse(output).result;
}

const query = (soql) => sf(`data query --query "${soql}"`).records;
const intakeEvents = (key) =>
  query(`SELECT Id, Status__c, Reason__c FROM AR_Event__c WHERE Event_Key__c = '${key}-intake'`);
const intakeInvoices = (key) =>
  query(
    `SELECT Id, Status__c, CreatedBy.Username FROM Invoice__c WHERE Invoice_Number__c = '${key}'`
  );

const invoiceCases = (key) =>
  query(
    "SELECT Id, IsClosed, EntitlementId, Owner.Name, Owner.Type, CreatedBy.Username " +
      `FROM Case WHERE Invoice__r.Invoice_Number__c = '${key}'`
  );

const caseMilestones = (caseId) =>
  query(`SELECT CompletionDate FROM CaseMilestone WHERE CaseId = '${caseId}'`);

const storedEvents = (key) =>
  query(`SELECT Id FROM AR_Event__c WHERE Invoice_Number__c = '${key}'`);

// A check may have stopped anywhere. Cases and the invoice go first, because they point at the
// others; the entitlement the Flow made goes before the account.
function removeIntakeRecords(key, accountId) {
  for (const { Id } of invoiceCases(key)) {
    sf(`data delete record --sobject Case --record-id ${Id}`);
  }
  for (const { Id } of query(`SELECT Id FROM Entitlement WHERE AccountId = '${accountId}'`)) {
    sf(`data delete record --sobject Entitlement --record-id ${Id}`);
  }
  for (const { Id } of intakeInvoices(key)) {
    sf(`data delete record --sobject Invoice__c --record-id ${Id}`);
  }
  for (const { Id } of storedEvents(key)) {
    sf(`data delete record --sobject AR_Event__c --record-id ${Id}`);
  }
}

// Only a real delivery shows which user the platform runs the subscriber as.
async function checkProcessing(key, integrationUser) {
  const event = await retry(DELIVERY_ATTEMPTS, DELIVERY_PAUSE_MS, "Waiting for delivery", () => {
    const found = intakeEvents(key)[0];
    if (!found || found.Status__c === "ACCEPTED") throw new Error("the event is not processed yet");
    return found;
  });
  const problems = findProcessingProblems({
    event,
    invoices: intakeInvoices(key),
    integrationUser
  });
  if (problems.length > 0) throw new Error(problems.join("; "));
  console.log("ok: the subscriber applied the event as the integration user");
}

async function call(token, method, path, body) {
  const base = path.startsWith("/services/") ? "" : API;
  const response = await fetch(`${token.instanceUrl}${base}${path}`, {
    method,
    headers: {
      Authorization: `Bearer ${token.accessToken}`,
      "Content-Type": "application/json"
    },
    body: body && JSON.stringify(body)
  });
  const text = await response.text();
  return { status: response.status, body: text ? JSON.parse(text) : null };
}

async function expectStatus(label, expected, request) {
  const { status, body } = await request;
  if (status !== expected) {
    throw new Error(`${label}: expected ${expected}, got ${status} ${JSON.stringify(body)}`);
  }
  console.log(`ok: ${label}`);
  return body;
}

// A refusal counts only for the expected reason: a malformed request also answers 400.
async function expectRefusal(label, errorCode, request) {
  const { status, body } = await request;
  if (status < 400 || body?.[0]?.errorCode !== errorCode) {
    throw new Error(`${label}: expected ${errorCode}, got ${status} ${JSON.stringify(body)}`);
  }
  console.log(`ok: refused: ${label}`);
}

// Describe results show object and field access without touching a record.
async function checkSchema(token) {
  const describe = (name) =>
    expectStatus(`describe ${name}`, 200, call(token, "GET", `/sobjects/${name}/describe`));
  const problems = findAccessProblems({
    event: await describe("AR_Event__c"),
    account: await describe("Account")
  });
  if (problems.length > 0) throw new Error(problems.join("; "));
}

async function checkAccount(token, path, key) {
  // The account belongs to the admin: only the sharing rule can grant this.
  await retry(SHARE_ATTEMPTS, SHARE_PAUSE_MS, "Waiting for sharing", () =>
    expectStatus(
      "edit a credit field on a shared AR customer",
      204,
      call(token, "PATCH", path, { Credit_Status__c: "Watch" })
    )
  );
  await expectRefusal(
    "change the customer key",
    "INVALID_FIELD_FOR_INSERT_UPDATE",
    call(token, "PATCH", path, { AR_Customer_Id__c: `${key}-X` })
  );
  await expectRefusal(
    "rename the account",
    "FIELD_CUSTOM_VALIDATION_EXCEPTION",
    call(token, "PATCH", path, { Name: "Renamed by integration" })
  );
}

// The real endpoint as the AR platform would call it: class access, sharing and the unique key.
async function checkIntake(token, key) {
  const batch = {
    events: [
      {
        eventId: `${key}-intake`,
        type: "PAYMENT_APPLIED",
        customerId: key,
        invoiceNumber: key,
        sequence: 1,
        openBalance: 0
      }
    ]
  };
  const post = (label) =>
    expectStatus(label, 200, call(token, "POST", "/services/apexrest/ar/v1/events", batch));
  const problems = findIntakeProblems(await post("post an event"), await post("post it again"));
  if (problems.length > 0) throw new Error(problems.join("; "));
  console.log("ok: a new event is ACCEPTED, and DUPLICATE when sent again");
}

// The past-due notice and the payment, sent as the AR platform would send them.
async function checkCollections(token, key, integrationUser) {
  const send = async (suffix, type, sequence, openBalance) => {
    const event = {
      eventId: `${key}-${suffix}`,
      type,
      customerId: key,
      invoiceNumber: key,
      sequence,
      openBalance
    };
    await expectStatus(
      `post ${type}`,
      200,
      call(token, "POST", "/services/apexrest/ar/v1/events", { events: [event] })
    );
  };
  const expectCase = async (expected) => {
    await retry(DELIVERY_ATTEMPTS, DELIVERY_PAUSE_MS, "Waiting for the case", () => {
      const cases = invoiceCases(key);
      const milestones = cases.length === 1 ? caseMilestones(cases[0].Id) : [];
      const problems = findCaseProblems({ expected, cases, milestones, integrationUser });
      if (problems.length > 0) throw new Error(problems.join("; "));
    });
    console.log(`ok: the collections case is ${expected}, with its two milestones`);
  };

  await send("past-due", "INVOICE_PAST_DUE", 2, 250);
  await expectCase("open");
  await send("paid", "PAYMENT_APPLIED", 3, 0);
  await expectCase("closed");
}

// Works on committed records and removes them afterwards, whatever happens.
async function checkRecords(token, integrationUser) {
  const key = `CHECK-${Date.now()}`;
  const account = sf(
    `data create record --sobject Account --values "Name='Access check' AR_Customer_Id__c=${key}"`
  );
  let eventId;
  try {
    await checkAccount(token, `/sobjects/Account/${account.id}`, key);
    await checkIntake(token, key);
    await checkProcessing(key, integrationUser);
    await checkCollections(token, key, integrationUser);
    const created = await expectStatus(
      "create an AR event",
      201,
      call(token, "POST", "/sobjects/AR_Event__c", { Event_Key__c: key, Status__c: "ACCEPTED" })
    );
    eventId = created.id;
    await expectRefusal(
      "delete the AR event",
      "INSUFFICIENT_ACCESS_OR_READONLY",
      call(token, "DELETE", `/sobjects/AR_Event__c/${eventId}`)
    );
  } finally {
    if (eventId) sf(`data delete record --sobject AR_Event__c --record-id ${eventId}`);
    removeIntakeRecords(key, account.id);
    sf(`data delete record --sobject Account --record-id ${account.id}`);
  }
}

async function main() {
  const login = readConnection(process.env.SECRETS_DIR);
  const token = await retry(LOGIN_ATTEMPTS, LOGIN_PAUSE_MS, "Waiting for the OAuth app", () =>
    requestToken(login)
  );
  console.log("ok: JWT bearer login as the integration user");

  await checkSchema(token);
  await checkRecords(token, login.connection.username);
  console.log("Integration user access: as documented.");
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  main().catch((error) => {
    console.error(`Integration user access: FAILED. ${error.message}`);
    process.exit(1);
  });
}
