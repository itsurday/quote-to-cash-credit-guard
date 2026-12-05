// Runs scripts/verify-local.sh in a throwaway project with stand-in commands.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { copyFileSync, mkdirSync, mkdtempSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { runScript, writeCommand } from "../helpers/bash.mjs";

const source = fileURLToPath(new URL("../../scripts/verify-local.sh", import.meta.url));

const FAKE_NPM = `#!/usr/bin/env bash
[[ "$*" == *"$FAKE_FAILING"* ]] && { echo "npm broke"; exit 1; }
echo "ok"
echo "ℹ pass 26"
echo "No Apex tests yet. npm sees ALLOW_CREATE=[$ALLOW_CREATE]"
`;
const FAKE_SF = `#!/usr/bin/env bash
echo "Found 0 violations."
`;
const FAKE_SETUP = `#!/usr/bin/env bash
echo "ALLOW_CREATE=$ALLOW_CREATE"
echo "force-app holds no metadata yet. Nothing to deploy."
[[ "$FAKE_FAILING" != "setup" ]]
`;
const FAKE_APEX = `#!/usr/bin/env bash
echo "No Apex tests yet."
`;
const FAKE_DEMO = `#!/usr/bin/env bash
echo "Matches demo.expected.json"
`;
const FAKE_ACCESS = 'console.log("Integration user access: as documented.");\n';

function runVerify({ failing = "nothing", locale = "C.UTF-8" } = {}) {
  const project = mkdtempSync(join(tmpdir(), "verify-test-"));
  const commands = join(project, "bin");
  mkdirSync(join(project, "scripts"));
  mkdirSync(commands);
  copyFileSync(source, join(project, "scripts", "verify-local.sh"));
  writeCommand(join(project, "scripts", "setup.sh"), FAKE_SETUP);
  writeCommand(join(project, "scripts", "run-apex-tests.sh"), FAKE_APEX);
  writeCommand(join(project, "scripts", "check-demo.sh"), FAKE_DEMO);
  writeFileSync(join(project, "scripts", "check-integration-access.mjs"), FAKE_ACCESS);
  writeCommand(join(commands, "npm"), FAKE_NPM);
  writeCommand(join(commands, "sf"), FAKE_SF);
  return runScript(join(project, "scripts", "verify-local.sh"), {
    commandDirectory: commands,
    env: { FAKE_FAILING: failing, ALLOW_CREATE: "", LC_ALL: locale }
  });
}

describe("scripts/verify-local.sh", () => {
  test("exits 0 and reports every check as passed", () => {
    const result = runVerify();
    assert.equal(result.status, 0, result.stdout + result.stderr);
    assert.equal(result.stdout.match(/\| PASS \|/g).length, 8);
    assert.match(result.stdout, /RESULT: PASS/);
  });

  test("shows what a passing check did not cover", () => {
    const { stdout } = runVerify();
    assert.match(stdout, /Nothing to deploy/);
    assert.match(stdout, /No Apex tests yet/);
  });

  test("runs the remaining checks after a failure and exits 1", () => {
    const result = runVerify({ failing: "format:check" });
    assert.equal(result.status, 1);
    assert.match(result.stdout, /\| Format check \| FAIL \|/);
    assert.equal(result.stdout.match(/\| PASS \|/g).length, 7);
    assert.match(result.stdout, /npm broke/);
    assert.match(result.stdout, /RESULT: FAIL/);
  });

  test("does not run Apex tests against a failed setup", () => {
    const result = runVerify({ failing: "setup" });
    assert.equal(result.status, 1);
    assert.match(result.stdout, /\| Apex tests and coverage gate \| SKIPPED \|/);
    assert.match(result.stdout, /\| Integration user access \| SKIPPED \|/);
    assert.match(result.stdout, /\| Demo replay, twice \| SKIPPED \|/);
  });

  test("does not let setup create an org unless asked", () => {
    assert.match(runVerify({ failing: "setup" }).stdout, /ALLOW_CREATE=false/);
  });

  test("keeps its org setting away from the other checks", () => {
    const { stdout } = runVerify();
    assert.ok(stdout.includes("npm sees ALLOW_CREATE=[]"), stdout);
  });

  test("shows the Node test counts in any locale", () => {
    assert.ok(runVerify({ locale: "C" }).stdout.includes("ℹ pass 26"));
  });
});
