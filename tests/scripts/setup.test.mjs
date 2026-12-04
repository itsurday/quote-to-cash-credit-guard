// Runs scripts/setup.sh against a stand-in `sf` command, so no org is touched.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { execFileSync, spawnSync } from "node:child_process";
import { chmodSync, existsSync, mkdtempSync, readFileSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { delimiter, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

const script = fileURLToPath(new URL("../../scripts/setup.sh", import.meta.url));

// On Windows a bare "bash" can resolve to WSL, so prefer the one shipped with Git.
function findBash() {
  if (process.platform !== "win32") return "bash";
  const execPath = execFileSync("git", ["--exec-path"], { encoding: "utf8" }).trim();
  const gitBash = resolve(execPath, "../../../bin/bash.exe");
  return existsSync(gitBash) ? gitBash : "bash";
}

const FAKE_SF = `#!/usr/bin/env bash
echo "$*" >> "$FAKE_SF_LOG"
case "$1 $2" in
  "data query") [[ "$FAKE_ORG_ANSWERS" == "true" ]] ;;
  "alias list") echo "{\\"status\\":0,\\"result\\":$FAKE_ALIASES}" ;;
  "org list") echo "{\\"status\\":0,\\"result\\":[{\\"name\\":\\"ActiveScratchOrgs\\",\\"max\\":20,\\"remaining\\":$FAKE_REMAINING},{\\"name\\":\\"DailyScratchOrgs\\",\\"max\\":40,\\"remaining\\":40}]}" ;;
  *) exit 0 ;;
esac
`;

function runSetup({ answers = false, aliases = [], remaining = 10 } = {}) {
  const directory = mkdtempSync(join(tmpdir(), "setup-test-"));
  const log = join(directory, "calls.log");
  writeFileSync(join(directory, "sf"), FAKE_SF);
  chmodSync(join(directory, "sf"), 0o755);
  writeFileSync(log, "");
  const pathKey = Object.keys(process.env).find((key) => key.toUpperCase() === "PATH");
  const result = spawnSync(findBash(), [script], {
    encoding: "utf8",
    env: {
      ...process.env,
      [pathKey]: `${directory}${delimiter}${process.env[pathKey]}`,
      ORG_ALIAS: "test-alias",
      FAKE_SF_LOG: log,
      FAKE_ORG_ANSWERS: String(answers),
      FAKE_ALIASES: JSON.stringify(aliases),
      FAKE_REMAINING: String(remaining)
    }
  });
  return { ...result, calls: readFileSync(log, "utf8") };
}

describe("scripts/setup.sh", () => {
  test("reuses an org that answers", () => {
    const result = runSetup({ answers: true });
    assert.equal(result.status, 0, result.stderr);
    assert.doesNotMatch(result.calls, /org create scratch/);
  });

  test("creates an org when the alias is unknown", () => {
    const result = runSetup();
    assert.equal(result.status, 0, result.stderr);
    assert.match(result.calls, /org create scratch .*--alias test-alias/);
  });

  test("does not replace a known org that fails to answer", () => {
    const result = runSetup({ aliases: [{ alias: "test-alias", value: "someone@example.com" }] });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /does not answer/);
    assert.doesNotMatch(result.calls, /org create scratch/);
  });

  test("refuses to create an org when the Dev Hub is nearly out", () => {
    const result = runSetup({ remaining: 2 });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /Fewer than 3/);
    assert.doesNotMatch(result.calls, /org create scratch/);
  });
});
