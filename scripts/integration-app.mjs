// Helpers for scripts/setup.sh around the External Client App (ADR 0010).
//   render <certificate.crt> <output directory>
//       copies config/external-client-app with the certificate filled in
//   connection <retrieved directory> <user query JSON> <output file>
//       records the instance URL, username and consumer key for the JWT login. Reads the
//       `sf org display --json` output on stdin, so its access token never reaches a file.
import { cpSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const TEMPLATE = fileURLToPath(new URL("../config/external-client-app", import.meta.url));
const GLOBAL_SETTINGS = "AR_Replay_App_glbl.ecaGlblOauth";

export function injectCertificate(template, pem) {
  const match = pem.match(/-----BEGIN CERTIFICATE-----([\s\S]+?)-----END CERTIFICATE-----/);
  if (!match) throw new Error("The file is not a certificate");
  return template.replace("__CERTIFICATE__", match[1].replace(/\s/g, ""));
}

// Picks three values by name: the org display output also holds an access token.
export function connectionDetails({ globalOauthXml, userQuery, orgDisplay }) {
  const consumerKey = globalOauthXml.match(/<consumerKey>([^<]+)<\/consumerKey>/)?.[1];
  const username = userQuery.result?.records?.[0]?.Username;
  const instanceUrl = orgDisplay.result?.instanceUrl;
  if (!consumerKey) throw new Error("The org returned no consumer key for the OAuth app");
  if (!username) throw new Error("The org has no active integration user");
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
  const commands = { render, connection };
  if (!commands[command]) throw new Error(`Unknown command: ${command}`);
  commands[command](...args);
}
