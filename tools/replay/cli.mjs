// The AR platform's side of the demo.
//   npm run replay -- fixtures/demo.json            send, summarise and compare
//   npm run replay -- --find "AR-D001"              look a customer up
// Signs in as the integration user with the details scripts/setup.sh left in .secrets/.
// Exit code: 0 the org matches, 1 it does not or the run failed, 2 the arguments are wrong.
import { readFileSync } from "node:fs";
import { basename } from "node:path";
import { pathToFileURL } from "node:url";
import { parseArgs } from "node:util";
import { readConnection, requestToken } from "./auth.mjs";
import { findDifferences, formatSummary } from "./compare.mjs";
import { readState, sendEvents, waitForLedger } from "./replay.mjs";
import { createClient } from "./salesforce.mjs";

const USAGE = `Usage:
  npm run replay -- <fixture.json> [--expected <file>]
  npm run replay -- --find <customer ID or name>
The expected file defaults to <fixture>.expected.json.`;
const SHOWN_DIFFERENCES = 30;

class UsageError extends Error {}

function readArguments(argv) {
  let parsed;
  try {
    parsed = parseArgs({
      args: argv,
      allowPositionals: true,
      options: { expected: { type: "string" }, find: { type: "string" } }
    });
  } catch (error) {
    throw new UsageError(error.message);
  }
  const { values, positionals } = parsed;
  const wanted = values.find === undefined ? 1 : 0;
  if (positionals.length !== wanted) throw new UsageError("Name one fixture file, or --find");
  return {
    find: values.find,
    fixture: positionals[0],
    expected: values.expected ?? positionals[0]?.replace(/\.json$/, ".expected.json")
  };
}

function readJson(path, hasShape) {
  const content = JSON.parse(readFileSync(path, "utf8"));
  if (!hasShape(content)) throw new Error(`${path} does not have the expected shape`);
  return content;
}

const isFixture = (content) => Array.isArray(content.events) && content.events.length > 0;
const isExpected = (content) =>
  Array.isArray(content.events?.rejected) &&
  Array.isArray(content.invoices) &&
  Array.isArray(content.accounts);

async function find(client, text, out) {
  const accounts = await client.findAccounts(text);
  for (const account of accounts) {
    out(
      [
        account.AR_Customer_Id__c,
        account.Name,
        account.Credit_Status__c ?? "-",
        `past due ${account.Past_Due_Amount__c ?? 0}`
      ].join("  ")
    );
  }
  if (accounts.length === 0) out("No AR customer matches.");
  return accounts.length > 0 ? 0 : 1;
}

async function replay(client, { events, expected, expectedName }, { out, pause }) {
  const answers = await sendEvents(client, events, out);
  const allUnknown = answers.every((answer) => answer.reason === "UNKNOWN_CUSTOMER");
  if (allUnknown && expected.events.rejected.length < answers.length) {
    throw new Error(
      "Every event was rejected as UNKNOWN_CUSTOMER. Load the customers with bash scripts/setup.sh."
    );
  }
  const stored = await waitForLedger(client, answers, { out, pause });
  const state = await readState(client, expected);
  out("");
  out(formatSummary({ answers, stored }));

  const differences = findDifferences({ expected, answers, stored, state });
  if (differences.length === 0) {
    out(
      `Matches ${expectedName}: ${expected.invoices.length} invoices and ` +
        `${expected.accounts.length} accounts.`
    );
    return 0;
  }
  out(`Does NOT match ${expectedName}: ${differences.length} differences`);
  for (const difference of differences.slice(0, SHOWN_DIFFERENCES)) out(`  ${difference}`);
  if (differences.length > SHOWN_DIFFERENCES) {
    out(`  and ${differences.length - SHOWN_DIFFERENCES} more`);
  }
  return 1;
}

export async function main(argv, dependencies = {}) {
  const {
    connect = () => requestToken(readConnection(process.env.SECRETS_DIR)),
    fetch,
    pause = (milliseconds) => new Promise((resolve) => setTimeout(resolve, milliseconds)),
    out = console.log
  } = dependencies;
  try {
    const args = readArguments(argv);
    // Files are read before signing in, so a typing mistake costs nothing.
    const input = args.fixture && {
      events: readJson(args.fixture, isFixture).events,
      expected: readJson(args.expected, isExpected),
      expectedName: basename(args.expected)
    };
    const client = createClient({ token: await connect(), fetch, pause });
    return input ? await replay(client, input, { out, pause }) : await find(client, args.find, out);
  } catch (error) {
    if (error instanceof UsageError) {
      out(`${error.message}\n${USAGE}`);
      return 2;
    }
    out(`Replay failed: ${error.message}`);
    return 1;
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = await main(process.argv.slice(2));
}
