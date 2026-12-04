import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { mkdtempSync, writeFileSync, readFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { evaluateCoverage } from "../../scripts/check-coverage.mjs";

const fixturePath = fileURLToPath(
  new URL("../fixtures/test-result-codecoverage.json", import.meta.url)
);
const report = JSON.parse(readFileSync(fixturePath, "utf8"));
const config = (...classes) => ({ minimumPercent: 90, classes });

describe("evaluateCoverage", () => {
  test("passes a class exactly at the minimum", () => {
    const result = evaluateCoverage(config("ArEventIntakeService"), report);
    assert.equal(result.passed, true);
    assert.equal(result.rows[0].percent, 90);
  });

  test("does not trust the rounded percentage: 224 of 250 lines is below 90", () => {
    const result = evaluateCoverage(config("InvoiceLedgerService"), report);
    assert.equal(result.passed, false);
    assert.equal(result.rows[0].percent, 89.6);
  });

  test("fails the whole gate when one of several classes is below", () => {
    const result = evaluateCoverage(config("ArEventIntakeService", "CreditPolicyService"), report);
    assert.equal(result.passed, false);
    assert.deepEqual(
      result.rows.map((row) => row.passed),
      [true, false]
    );
  });

  test("fails a listed class that is missing from the report", () => {
    const result = evaluateCoverage(config("RenamedService"), report);
    assert.equal(result.passed, false);
    assert.match(result.rows[0].reason, /not in the coverage report/);
  });

  test("matches class names without regard to case, as Apex does", () => {
    assert.equal(evaluateCoverage(config("areventintakeservice"), report).passed, true);
  });

  test("fails a listed class with no executable lines", () => {
    const empty = [{ name: "Hollow", totalLines: 0, totalCovered: 0 }];
    assert.equal(evaluateCoverage(config("Hollow"), empty).passed, false);
  });

  test("passes when no class is listed yet", () => {
    assert.deepEqual(evaluateCoverage(config(), []), { passed: true, rows: [] });
  });

  test("rejects a configuration that could silently disable the gate", () => {
    assert.throws(() => evaluateCoverage({ classes: ["A"] }, report), /minimumPercent/);
    assert.throws(
      () => evaluateCoverage({ minimumPercent: 0, classes: [] }, report),
      /minimumPercent/
    );
    assert.throws(() => evaluateCoverage({ minimumPercent: 90 }, report), /classes/);
    assert.throws(() => evaluateCoverage({ minimumPercent: 90, classes: [""] }, report), /classes/);
  });

  test("rejects a report that is not a list of classes", () => {
    assert.throws(() => evaluateCoverage(config("A"), { result: [] }), /coverage report/);
    assert.throws(() => evaluateCoverage(config("A"), [{ name: "A" }]), /coverage report/);
  });
});

describe("check-coverage command", () => {
  const script = fileURLToPath(new URL("../../scripts/check-coverage.mjs", import.meta.url));
  const run = (classes, reportPath = fixturePath) => {
    const directory = mkdtempSync(join(tmpdir(), "coverage-gate-"));
    const configPath = join(directory, "critical-classes.json");
    writeFileSync(configPath, JSON.stringify(config(...classes)));
    return spawnSync(process.execPath, [script, "--config", configPath, "--report", reportPath], {
      encoding: "utf8",
      env: { ...process.env, GITHUB_STEP_SUMMARY: "" }
    });
  };

  test("exits 0 and prints a table when every class passes", () => {
    const result = run(["ArEventIntakeService"]);
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.stdout, /ArEventIntakeService \| 90\.00% \| pass/);
  });

  test("exits 1 when a class is below the minimum", () => {
    const result = run(["CreditPolicyService"]);
    assert.equal(result.status, 1);
    assert.match(result.stdout, /CreditPolicyService \| 50\.00% \| FAIL/);
  });

  test("exits 2 when classes are listed but there is no report", () => {
    const result = run(["ArEventIntakeService"], "no-such-report.json");
    assert.equal(result.status, 2);
    assert.match(result.stderr, /no-such-report\.json/);
  });

  test("exits 0 without a report when no class is listed", () => {
    const result = run([], "no-such-report.json");
    assert.equal(result.status, 0, result.stderr);
  });
});
