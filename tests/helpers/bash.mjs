// Helpers for tests that run a shell script with stand-in commands on the PATH.
import { execFileSync, spawnSync } from "node:child_process";
import { chmodSync, existsSync, writeFileSync } from "node:fs";
import { delimiter, join, resolve } from "node:path";

// On Windows a bare "bash" can resolve to WSL, so prefer the one shipped with Git.
function findBash() {
  if (process.platform !== "win32") return "bash";
  const execPath = execFileSync("git", ["--exec-path"], { encoding: "utf8" }).trim();
  const gitBash = resolve(execPath, "../../../bin/bash.exe");
  return existsSync(gitBash) ? gitBash : "bash";
}

export function writeCommand(path, content) {
  writeFileSync(path, content);
  chmodSync(path, 0o755);
}

export function runScript(script, { commandDirectory, env }) {
  const pathKey = Object.keys(process.env).find((key) => key.toUpperCase() === "PATH");
  return spawnSync(findBash(), [join(script)], {
    encoding: "utf8",
    env: {
      ...process.env,
      [pathKey]: `${commandDirectory}${delimiter}${process.env[pathKey]}`,
      ...env
    }
  });
}
