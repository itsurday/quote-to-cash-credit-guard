// npm run cpq:golden [-- <fixture file>]
// Settings (environment variables): ORG_ALIAS, the CPQ scratch org (default qtc-cpq).
import { readFileSync } from "node:fs";
import { runGolden } from "./golden.mjs";
import { formatTable } from "./report.mjs";
import { createOrg } from "./sf.mjs";

const file = process.argv[2] ?? "fixtures/cpq/golden-quotes.json";
try {
  const fixture = JSON.parse(readFileSync(file, "utf8"));
  const results = await runGolden({
    fixture,
    org: createOrg({ alias: process.env.ORG_ALIAS ?? "qtc-cpq" })
  });
  console.log(formatTable(results));
  process.exit(results.every((result) => result.passed) ? 0 : 1);
} catch (error) {
  console.error(error.message);
  process.exit(2);
}
