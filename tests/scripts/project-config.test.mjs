import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const readJson = (path) => JSON.parse(readFileSync(new URL(`../../${path}`, import.meta.url)));

test("project skeleton: sfdx project has a default package directory", () => {
  const project = readJson("sfdx-project.json");
  assert.ok(project.packageDirectories.some((dir) => dir.default && dir.path === "force-app"));
});

test("project skeleton: scratch definition enables what the design needs", () => {
  const def = readJson("config/project-scratch-def.json");
  assert.equal(def.edition, "Developer");
  assert.ok(def.features.includes("Entitlements"));
  assert.equal(def.settings.quoteSettings.enableQuote, true);
  assert.equal(def.settings.omniChannelSettings.enableOmniChannel, true);
  assert.equal(def.settings.entitlementSettings.enableEntitlements, true);
});

test("the CPQ definition is the project definition plus the CPQ feature", () => {
  const main = readJson("config/project-scratch-def.json");
  const cpq = readJson("config/cpq-scratch-def.json");
  assert.ok(!main.features.includes("CPQ"));
  assert.equal(cpq.edition, "Developer");
  assert.deepEqual(cpq.features, [...main.features, "CPQ"]);
  assert.deepEqual(cpq.settings, main.settings);
});
