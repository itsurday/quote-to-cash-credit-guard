// Runs scripts/check-demo.sh with stand-in commands, so no org is touched.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { runScript, writeCommand } from "../helpers/bash.mjs";

const script = fileURLToPath(new URL("../../scripts/check-demo.sh", import.meta.url));
const FAKE = (name) => `#!/usr/bin/env bash
echo "${name} $*" >> "$FAKE_LOG"
[[ "$FAKE_FAILING" != "${name}" ]]
`;

function runDemo(failing = "nothing") {
  const directory = mkdtempSync(join(tmpdir(), "demo-test-"));
  try {
    const log = join(directory, "calls.log");
    writeFileSync(log, "");
    writeCommand(join(directory, "sf"), FAKE("sf"));
    writeCommand(join(directory, "node"), FAKE("node"));
    const result = runScript(script, {
      commandDirectory: directory,
      env: { ORG_ALIAS: "test-alias", FAKE_LOG: log, FAKE_FAILING: failing }
    });
    return { ...result, calls: readFileSync(log, "utf8").trim().split("\n") };
  } finally {
    rmSync(directory, { recursive: true, force: true });
  }
}

describe("scripts/check-demo.sh", () => {
  test("resets the demo records, then replays the fixture twice", () => {
    const { status, stderr, calls } = runDemo();
    assert.equal(status, 0, stderr);
    assert.deepEqual(calls, [
      "sf apex run --file scripts/apex/reset-demo.apex --target-org test-alias",
      "node tools/replay/cli.mjs fixtures/demo.json",
      "node tools/replay/cli.mjs fixtures/demo.json"
    ]);
  });

  test("stops at the first replay that does not match", () => {
    const { status, calls } = runDemo("node");
    assert.notEqual(status, 0);
    assert.equal(calls.length, 2);
  });

  test("replays nothing when the reset fails", () => {
    const { status, calls } = runDemo("sf");
    assert.notEqual(status, 0);
    assert.equal(calls.length, 1);
  });
});
