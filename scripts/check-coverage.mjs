// Coverage gate: every class listed in config/critical-classes.json must reach the minimum.
// An org-wide average can hide a weak class, so the gate works class by class (ADR 0008).
//
//   node scripts/check-coverage.mjs [--config <file>] [--report <file>]
//
// Exit codes: 0 pass, 1 a class is below the minimum or missing, 2 the input is unusable.
import { appendFileSync, readFileSync } from "node:fs";
import { resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseArgs } from "node:util";

const DEFAULT_CONFIG = "config/critical-classes.json";
const DEFAULT_REPORT = "test-results/apex/test-result-codecoverage.json";

function validateConfig({ minimumPercent, classes } = {}) {
  if (typeof minimumPercent !== "number" || !(minimumPercent > 0 && minimumPercent <= 100)) {
    throw new Error("config: minimumPercent must be a number above 0 and at most 100");
  }
  const isName = (name) => typeof name === "string" && name.trim() !== "";
  if (!Array.isArray(classes) || !classes.every(isName)) {
    throw new Error("config: classes must be a list of class names");
  }
}

function indexReport(report) {
  const isEntry = (entry) =>
    typeof entry?.name === "string" &&
    Number.isInteger(entry.totalLines) &&
    Number.isInteger(entry.totalCovered);
  if (!Array.isArray(report) || !report.every(isEntry)) {
    throw new Error("coverage report: expected a list of { name, totalLines, totalCovered }");
  }
  // Apex names are case-insensitive.
  return new Map(report.map((entry) => [entry.name.toLowerCase(), entry]));
}

function judge(name, entry, minimumPercent) {
  if (!entry) {
    return { name, percent: 0, passed: false, reason: "not in the coverage report" };
  }
  if (entry.totalLines === 0) {
    return { name, percent: 0, passed: false, reason: "no executable lines" };
  }
  // Computed from line counts: the report's coveredPercent is rounded and could lift 89.6 to 90.
  const percent = (entry.totalCovered * 100) / entry.totalLines;
  const passed = percent >= minimumPercent;
  return { name, percent, passed, reason: passed ? "" : `below ${minimumPercent}%` };
}

export function evaluateCoverage(config, report) {
  validateConfig(config);
  if (config.classes.length === 0) {
    return { passed: true, rows: [] };
  }
  const byName = indexReport(report);
  const rows = config.classes.map((name) =>
    judge(name, byName.get(name.toLowerCase()), config.minimumPercent)
  );
  return { passed: rows.every((row) => row.passed), rows };
}

function formatTable({ rows }, minimumPercent) {
  if (rows.length === 0) {
    return "Coverage gate: no critical classes listed yet.";
  }
  const lines = rows.map((row) => {
    const verdict = row.passed ? "pass" : `FAIL (${row.reason})`;
    return `| ${row.name} | ${row.percent.toFixed(2)}% | ${verdict} |`;
  });
  return [
    `Coverage gate: critical classes need ${minimumPercent}%`,
    "",
    "| Class | Coverage | Result |",
    "|---|---|---|",
    ...lines
  ].join("\n");
}

function readJson(path) {
  try {
    return JSON.parse(readFileSync(path, "utf8"));
  } catch (error) {
    throw new Error(`cannot read ${path}: ${error.message}`, { cause: error });
  }
}

function main(argv) {
  const { values } = parseArgs({
    args: argv,
    options: {
      config: { type: "string", default: DEFAULT_CONFIG },
      report: { type: "string", default: DEFAULT_REPORT }
    }
  });
  const config = readJson(values.config);
  validateConfig(config);
  // With nothing listed there may be no Apex tests at all, so no report to read.
  const report = config.classes.length > 0 ? readJson(values.report) : [];
  const result = evaluateCoverage(config, report);
  const table = formatTable(result, config.minimumPercent);

  console.log(table);
  if (process.env.GITHUB_STEP_SUMMARY) {
    appendFileSync(process.env.GITHUB_STEP_SUMMARY, `${table}\n`);
  }
  return result.passed ? 0 : 1;
}

if (process.argv[1] && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (error) {
    console.error(`Coverage gate error: ${error.message}`);
    process.exitCode = 2;
  }
}
