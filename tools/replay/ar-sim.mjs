// Plays the AR system: polls the outbox, "issues" an invoice for each invoice request, sends the
// INVOICE_ISSUED event through the normal intake and acknowledges the message.
//   npm run ar-sim -- --once
//   npm run ar-sim -- --loop --interval 30 [--fail-rate 0.3]
// The event ID is the message key plus "-ISSUED" and the invoice number comes from the key, so a
// crash between the event and the ack is repaired by the next run: the intake answers DUPLICATE.
import { createHash } from "node:crypto";
import { pathToFileURL } from "node:url";
import { parseArgs } from "node:util";
import { readConnection, requestToken } from "./auth.mjs";
import { createClient } from "./salesforce.mjs";

const USAGE = `Usage:
  npm run ar-sim -- --once [--fail-rate 0.3]
  npm run ar-sim -- --loop [--interval 30] [--fail-rate 0.3]`;
const PAYMENT_TERMS_DAYS = 30;
const DAY_MS = 86_400_000;

class UsageError extends Error {}

function readArguments(argv) {
  let values;
  try {
    ({ values } = parseArgs({
      args: argv,
      options: {
        once: { type: "boolean" },
        loop: { type: "boolean" },
        interval: { type: "string", default: "30" },
        "fail-rate": { type: "string", default: "0" }
      }
    }));
  } catch (error) {
    throw new UsageError(error.message);
  }
  if (Boolean(values.once) === Boolean(values.loop))
    throw new UsageError("Choose --once or --loop");
  const interval = Number(values.interval);
  const failRate = Number(values["fail-rate"]);
  if (!(interval > 0)) throw new UsageError("--interval must be above 0 seconds");
  if (!(failRate >= 0 && failRate <= 1)) throw new UsageError("--fail-rate must be from 0 to 1");
  return { loop: Boolean(values.loop), interval, failRate };
}

export const invoiceNumberFor = (messageKey) =>
  `INV-${createHash("sha1").update(messageKey).digest("hex").slice(0, 10).toUpperCase()}`;

export function buildEvent(message, now) {
  const { customerId, amount } = message.payload;
  return {
    eventId: `${message.messageKey}-ISSUED`,
    type: "INVOICE_ISSUED",
    customerId,
    invoiceNumber: invoiceNumberFor(message.messageKey),
    sequence: 1,
    openBalance: amount,
    amount,
    dueDate: new Date(now.getTime() + PAYMENT_TERMS_DAYS * DAY_MS).toISOString().slice(0, 10)
  };
}

/** Handles one message: the ack item, and whether the intake stored a new invoice event. */
async function handle(client, message, { now, failRate, random }) {
  const ack = (result, error = null) => ({ messageKey: message.messageKey, result, error });
  if (random() < failRate) return { item: ack("FAILED", "Simulated AR outage"), issued: false };
  const [answer] = await client.postEvents([buildEvent(message, now)]);
  if (answer.status === "REJECTED") {
    const reason = `${answer.reason}: ${answer.detail ?? ""}`.trim().slice(0, 255);
    return { item: ack("FAILED", reason), issued: false };
  }
  // ACCEPTED is a new invoice; DUPLICATE means an earlier run already sent it. Both are done.
  return { item: ack("SENT"), issued: answer.status === "ACCEPTED" };
}

export async function pass(client, options) {
  const messages = await client.pullOutbox();
  const handled = [];
  for (const message of messages) handled.push(await handle(client, message, options));
  const items = handled.map(({ item }) => item);
  if (items.length > 0) await client.acknowledge(items);
  const count = (result) => items.filter((item) => item.result === result).length;
  return {
    polled: messages.length,
    issued: handled.filter(({ issued }) => issued).length,
    sent: count("SENT"),
    failed: count("FAILED")
  };
}

const formatSummary = ({ polled, issued, sent, failed }) =>
  [
    `polled        ${polled}`,
    `issued        ${issued}`,
    `acked SENT    ${sent}`,
    `acked FAILED  ${failed}`
  ].join("\n");

export async function main(argv, dependencies = {}) {
  const {
    connect = () => requestToken(readConnection(process.env.SECRETS_DIR)),
    fetch,
    pause = (ms) => new Promise((resolve) => setTimeout(resolve, ms)),
    out = console.log,
    now = () => new Date(),
    random = Math.random
  } = dependencies;
  try {
    const args = readArguments(argv);
    const client = createClient({ token: await connect(), fetch, pause });
    do {
      out(formatSummary(await pass(client, { now: now(), failRate: args.failRate, random })));
      if (args.loop) await pause(args.interval * 1000);
    } while (args.loop);
    return 0;
  } catch (error) {
    if (error instanceof UsageError) {
      out(`${error.message}\n${USAGE}`);
      return 2;
    }
    out(`AR simulator failed: ${error.message}`);
    return 1;
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  process.exitCode = await main(process.argv.slice(2));
}
