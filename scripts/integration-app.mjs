// Helpers for scripts/setup.sh around the External Client App (ADR 0010).
//   render <certificate.crt> <output directory>
//       copies config/external-client-app with the certificate filled in
//   subscriber <user query JSON> <output directory>
//       copies config/event-subscriber with the integration user as the running user
//   paused-trigger <output directory>
//       writes the signal trigger as inactive; deploying it stops the subscription
//   connection <retrieved directory> <user query JSON> <output file>
//       records the instance URL, username and consumer key for the JWT login. Reads the
//       `sf org display --json` output on stdin, so its access token never reaches a file.
import { cpSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const TEMPLATE = fileURLToPath(new URL("../config/external-client-app", import.meta.url));
const GLOBAL_SETTINGS = "AR_Replay_App_glbl.ecaGlblOauth";
const SUBSCRIBER_TEMPLATE = fileURLToPath(new URL("../config/event-subscriber", import.meta.url));
const SUBSCRIBER_CONFIG = "ArSignalSubscriber.platformEventSubscriberConfig";
const TRIGGERS = fileURLToPath(new URL("../force-app/main/default/triggers", import.meta.url));
const TRIGGER = "ArSignalTrigger.trigger";
const TRIGGER_PACKAGE = `<?xml version="1.0" encoding="UTF-8"?>
<Package xmlns="http://soap.sforce.com/2006/04/metadata">
    <types>
        <members>ArSignalTrigger</members>
        <name>ApexTrigger</name>
    </types>
    <version>68.0</version>
</Package>
`;

export function injectCertificate(template, pem) {
  const match = pem.match(/-----BEGIN CERTIFICATE-----([\s\S]+?)-----END CERTIFICATE-----/);
  if (!match) throw new Error("The file is not a certificate");
  return template.replace("__CERTIFICATE__", match[1].replace(/\s/g, ""));
}

function integrationUsername(userQuery) {
  const username = userQuery.result?.records?.[0]?.Username;
  if (!username) throw new Error("The org has no active integration user");
  return username;
}

// The running user of a subscriber is a username, which differs in every org.
export function injectUsername(template, userQuery) {
  return template.replace("__USERNAME__", integrationUsername(userQuery));
}

export function pausedTrigger(metaXml) {
  const active = "<status>Active</status>";
  if (!metaXml.includes(active)) throw new Error("The trigger metadata has no active status");
  return metaXml.replace(active, "<status>Inactive</status>");
}

// Picks three values by name: the org display output also holds an access token.
export function connectionDetails({ globalOauthXml, userQuery, orgDisplay }) {
  const consumerKey = globalOauthXml.match(/<consumerKey>([^<]+)<\/consumerKey>/)?.[1];
  const username = integrationUsername(userQuery);
  const instanceUrl = orgDisplay.result?.instanceUrl;
  if (!consumerKey) throw new Error("The org returned no consumer key for the OAuth app");
  if (!instanceUrl) throw new Error("The org reported no instance URL");
  return { instanceUrl, username, consumerKey };
}

function render(certificateFile, output) {
  cpSync(TEMPLATE, output, { recursive: true });
  const file = join(output, "extlClntAppGlobalOauthSets", GLOBAL_SETTINGS);
  writeFileSync(
    file,
    injectCertificate(readFileSync(file, "utf8"), readFileSync(certificateFile, "utf8"))
  );
}

function subscriber(userQueryFile, output) {
  cpSync(SUBSCRIBER_TEMPLATE, output, { recursive: true });
  const file = join(output, "PlatformEventSubscriberConfigs", SUBSCRIBER_CONFIG);
  const userQuery = JSON.parse(readFileSync(userQueryFile, "utf8"));
  writeFileSync(file, injectUsername(readFileSync(file, "utf8"), userQuery));
}

function writePausedTrigger(output) {
  const directory = join(output, "triggers");
  mkdirSync(directory, { recursive: true });
  const source = join(TRIGGERS, TRIGGER);
  writeFileSync(join(directory, TRIGGER), readFileSync(source, "utf8"));
  const meta = readFileSync(`${source}-meta.xml`, "utf8");
  writeFileSync(join(directory, `${TRIGGER}-meta.xml`), pausedTrigger(meta));
  writeFileSync(join(output, "package.xml"), TRIGGER_PACKAGE);
}

function findFile(directory, name) {
  const entry = readdirSync(directory, { recursive: true }).find((path) => path.endsWith(name));
  if (!entry) throw new Error(`The org did not return ${name}`);
  return join(directory, entry);
}

function connection(retrieved, userQueryFile, output) {
  const details = connectionDetails({
    globalOauthXml: readFileSync(findFile(retrieved, GLOBAL_SETTINGS), "utf8"),
    userQuery: JSON.parse(readFileSync(userQueryFile, "utf8")),
    orgDisplay: JSON.parse(readFileSync(0, "utf8"))
  });
  writeFileSync(output, `${JSON.stringify(details, null, 2)}\n`);
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const [command, ...args] = process.argv.slice(2);
  const commands = { render, subscriber, "paused-trigger": writePausedTrigger, connection };
  if (!commands[command]) throw new Error(`Unknown command: ${command}`);
  commands[command](...args);
}
