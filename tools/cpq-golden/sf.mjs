// The real `org` for golden.mjs: every call goes through the Salesforce CLI, which holds the login.
// No token passes through this code, so it needs no secret of its own (ADR 0020).
import { spawnSync } from "node:child_process";
import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";

const ROUTER = "services/apexrest/SBQQ/ServiceRouter";
const WORK = "test-results/cpq";

export function createOrg({ alias, run = spawnSync }) {
  // The alias reaches a shell on Windows, so it may only be a plain name.
  if (!/^[A-Za-z0-9._-]+$/.test(alias)) throw new Error(`Not a valid org alias: ${alias}`);
  mkdirSync(WORK, { recursive: true });
  let counter = 0;

  function sf(args) {
    // On Windows `sf` is a .cmd file, which only a shell can start, so every argument is quoted
    // (they hold spaces and "&"). No argument contains a double quote or a percent sign.
    const windows = process.platform === "win32";
    const full = [...args, "--target-org", alias];
    const done = windows
      ? run(
          "sf",
          full.map((argument) => `"${argument}"`),
          { encoding: "utf8", shell: true }
        )
      : run("sf", full, { encoding: "utf8" });
    if (done.status !== 0) {
      throw new Error(
        `sf ${args.slice(0, 3).join(" ")} failed: ${(done.stderr || done.stdout).slice(0, 1000)}`
      );
    }
    return done.stdout;
  }

  function request(path, method, body) {
    const args = ["api", "request", "rest", path, "--method", method];
    if (body !== undefined) {
      const file = join(WORK, `golden-request-${++counter}.json`);
      writeFileSync(file, JSON.stringify(body));
      args.push("--header", "Content-Type:application/json", "--body", `@${file}`);
    }
    const text = sf(args);
    try {
      return JSON.parse(text);
    } catch {
      throw new Error(`The org did not answer with JSON: ${text.slice(0, 500)}`);
    }
  }

  const query = (soql) =>
    JSON.parse(sf(["data", "query", "--json", "--query", soql])).result.records;

  return {
    async catalogue() {
      const [pricebook] = query("SELECT Id FROM Pricebook2 WHERE IsStandard = true");
      const entries = query(
        "SELECT Id, Product2Id, Product2.ProductCode FROM PricebookEntry " +
          `WHERE Pricebook2Id = '${pricebook.Id}' AND Product2.QTC_Key__c LIKE 'qtc-%'`
      );
      const options = query(
        "SELECT Id, SBQQ__OptionalSKU__r.ProductCode FROM SBQQ__ProductOption__c WHERE QTC_Key__c LIKE 'qtc-%'"
      );
      return {
        pricebookId: pricebook.Id,
        products: Object.fromEntries(
          entries.map((entry) => [
            entry.Product2.ProductCode,
            { productId: entry.Product2Id, entryId: entry.Id }
          ])
        ),
        options: Object.fromEntries(
          options.map((option) => [option.SBQQ__OptionalSKU__r.ProductCode, option.Id])
        )
      };
    },
    create: (body) => request("services/data/v68.0/composite", "POST", body),
    read: (quoteId) => request(`${ROUTER}?reader=SBQQ.QuoteAPI.QuoteReader&uid=${quoteId}`, "GET"),
    calculate: (model) =>
      request(`${ROUTER}?loader=SBQQ.QuoteAPI.QuoteCalculator`, "PATCH", {
        context: JSON.stringify({ quote: model })
      }),
    async remove(body) {
      request("services/data/v68.0/composite", "POST", body);
    }
  };
}
