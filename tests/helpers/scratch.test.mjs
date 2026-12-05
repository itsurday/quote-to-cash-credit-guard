// Tests work in throwaway folders; none may be left behind when the test process ends.
import { test } from "node:test";
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { existsSync } from "node:fs";

test("a scratch folder is gone when the process that made it ends", () => {
  const helper = new URL("./scratch.mjs", import.meta.url).href;
  const program = `
    const { scratchFolder } = await import(${JSON.stringify(helper)});
    const { writeFileSync } = await import("node:fs");
    const folder = scratchFolder("scratch-test-");
    writeFileSync(folder + "/file.txt", "content");
    process.stdout.write(folder);
  `;

  const result = spawnSync(process.execPath, ["--input-type=module", "--eval", program], {
    encoding: "utf8"
  });

  assert.equal(result.status, 0, result.stderr);
  assert.match(result.stdout, /scratch-test-/);
  assert.equal(existsSync(result.stdout), false);
});
