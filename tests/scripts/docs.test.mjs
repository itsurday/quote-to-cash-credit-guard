// The documents the definition of done asks for. No org is needed to notice a missing section,
// a dead link or a command in the demo script that names a file that is gone.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = fileURLToPath(new URL("../../", import.meta.url));
const read = (path) => readFileSync(join(root, path), "utf8");
const headings = (path) => [...read(path).matchAll(/^## (.+?)\r?$/gm)].map((match) => match[1]);
const documents = [
  "README.md",
  ...["docs", "docs/adr"].flatMap((folder) =>
    readdirSync(join(root, folder))
      .filter((name) => name.endsWith(".md"))
      .map((name) => `${folder}/${name}`)
  )
];

describe("documents", () => {
  test("the README follows the outline and says it is not affiliated", () => {
    const found = headings("README.md");
    for (const heading of [
      "Problem",
      "Solution",
      "Skills map",
      "How to run",
      "How to test",
      "Demo",
      "Architecture and decisions",
      "CPQ (optional org)"
    ]) {
      assert.ok(found.includes(heading), heading);
    }
    const readme = read("README.md").replace(/\r?\n>? ?/g, " ");
    assert.match(readme, /Personal portfolio project; not affiliated with any company/);
    assert.match(readme, /DevOps Center or Copado/);
    assert.doesNotMatch(readme, /Not built yet/);
  });

  test("ADR 0003 records whether price calculation runs without a person", () => {
    const adr = read("docs/adr/0003-cpq-real-package-or-nothing.md");
    assert.ok(
      headings("docs/adr/0003-cpq-real-package-or-nothing.md").includes("Week 2: price calculation")
    );
    assert.match(adr, /Outcome: \*\*\([abc]\)\*\*/);
    assert.doesNotMatch(read("README.md"), /Price calculation has not been tested/);
  });

  test("the CPQ section says what is configured, how to load it and that it is the real package", () => {
    const readme = read("README.md").replace(/\r/g, "");
    const section = readme.split("\n## CPQ (optional org)\n")[1]?.split("\n## ")[0] ?? "";
    const text = section.replace(/\n/g, " ");
    for (const part of [
      "bash scripts/setup-cpq.sh",
      "bash scripts/cpq/load-catalog.sh",
      "data/cpq/",
      "Ad Campaign Package",
      "Sponsored Listings",
      "Display Ads",
      "Campaign Analytics",
      "Onboarding Service",
      "real Salesforce CPQ package, not an imitation",
      "docs/adr/0018-cpq-catalogue-upsert-by-external-id.md"
    ]) {
      assert.ok(text.includes(part), part);
    }
    assert.doesNotMatch(readme, /CPQ price rules, bundles or golden quotes exist yet/);
  });

  test("every relative link points at a file that exists", () => {
    const dead = [];
    for (const path of documents) {
      for (const [, target] of read(path).matchAll(/\]\(([^)\s]+)\)/g)) {
        const file = target.split("#")[0];
        if (file === "" || /^[a-z]+:/i.test(file)) continue;
        if (!existsSync(join(root, dirname(path), file))) dead.push(`${path}: ${target}`);
      }
    }
    assert.deepEqual(dead, []);
  });

  test("the demo script runs to three minutes and names only files that exist", () => {
    const demo = read("docs/demo.md");
    assert.match(demo, /2:40.3:00/);
    const named = demo.match(/(?:scripts|fixtures)\/[\w./-]+\.(?:sh|mjs|apex|json)/g) ?? [];
    assert.ok(named.includes("fixtures/demo.json"));
    assert.ok(named.includes("scripts/apex/demo-quote.apex"));
    assert.deepEqual(
      named.filter((file) => !existsSync(join(root, file))),
      []
    );
  });

  test("the one-pager fits on a page and avoids developer terms", () => {
    const page = read("docs/one-pager.md");
    assert.ok(page.split(/\s+/).length <= 550, "longer than one page");
    assert.doesNotMatch(page, /Apex|SOQL|idempoten|metadata|platform event|JWT/i);
  });

  test("the AI log has at least five dated entries and says what was rejected", () => {
    const log = read("docs/ai-log.md");
    assert.ok((log.match(/^## \d{4}-\d{2}-\d{2}: /gm) ?? []).length >= 5);
    assert.ok((log.match(/\*\*Rejected/g) ?? []).length >= 5);
  });

  test("the first three decision records are there", () => {
    for (const prefix of ["0001-", "0002-", "0003-"]) {
      assert.ok(
        documents.some((path) => path.startsWith(`docs/adr/${prefix}`)),
        prefix
      );
    }
  });
});

describe("the contract's example", () => {
  const schema = JSON.parse(read("docs/api/ar-events.schema.json"));

  test("carries an example batch that uses only known properties and all required ones", () => {
    const [example] = schema.examples;
    const { properties, required } = schema.$defs.event;
    for (const event of example.events) {
      for (const name of Object.keys(event)) assert.ok(name in properties, name);
      for (const name of required) assert.ok(name in event, name);
      assert.ok(properties.type.enum.includes(event.type));
    }
  });
});
