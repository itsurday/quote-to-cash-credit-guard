// Renders the Finance approval process for one org (ADR 0014):
//   node scripts/approval-process.mjs <approver query JSON> <output directory>
// A Quote cannot be assigned to a queue, so the approvers are the users who hold Finance_Approver.
import { cpSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const TEMPLATE = fileURLToPath(new URL("../config/approval-process", import.meta.url));
const PROCESS = join("approvalProcesses", "Quote.Finance_Credit_Approval.approvalProcess");
const PLACEHOLDER = "<!-- __APPROVERS__ -->";
// The platform's limit for one approval step.
const MOST_APPROVERS = 25;
const XML_ENTITIES = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&apos;" };

const escapeXml = (text) => text.replace(/[&<>"']/g, (character) => XML_ENTITIES[character]);

export function injectApprovers(template, approverQuery) {
  const usernames = (approverQuery.result?.records ?? []).map((record) => record.Assignee.Username);
  if (usernames.length === 0) throw new Error("The org has no active user with Finance_Approver");
  if (usernames.length > MOST_APPROVERS) {
    throw new Error(`An approval step holds at most ${MOST_APPROVERS} approvers`);
  }
  if (!template.includes(PLACEHOLDER)) throw new Error("The template has no approver placeholder");
  const approvers = usernames
    .map((name) => `<approver><name>${escapeXml(name)}</name><type>user</type></approver>`)
    .join("\n            ");
  // A function, so that a "$" in a username is not read as a replacement pattern.
  return template.replace(PLACEHOLDER, () => approvers);
}

function render(queryFile, output) {
  cpSync(TEMPLATE, output, { recursive: true });
  const file = join(output, PROCESS);
  const query = JSON.parse(readFileSync(queryFile, "utf8"));
  writeFileSync(file, injectApprovers(readFileSync(file, "utf8"), query));
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [queryFile, output] = process.argv.slice(2);
  if (!queryFile || !output) {
    console.error(
      "Usage: node scripts/approval-process.mjs <approver query JSON> <output directory>"
    );
    process.exit(2);
  }
  render(queryFile, output);
}
