// The whole command against a stand-in org, with the committed demo fixtures.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { main } from "../../tools/replay/cli.mjs";
import { createFakeOrg } from "../helpers/fake-org.mjs";

const path = (name) => fileURLToPath(new URL(`../../${name}`, import.meta.url));
const read = (name) => JSON.parse(readFileSync(path(name), "utf8"));
const customers = read("data/Account.json").records.map((account) => account.AR_Customer_Id__c);
const DEMO = path("fixtures/demo.json");

async function run(args, org = createFakeOrg({ customers }), extra = {}) {
  const lines = [];
  const status = await main(args, {
    connect: async () => ({ instanceUrl: "https://x.example.com", accessToken: "SECRET-TOKEN" }),
    fetch: org.fetch,
    pause: async () => {},
    out: (line) => lines.push(line),
    ...extra
  });
  const output = lines.join("\n");
  assert.doesNotMatch(output, /SECRET-TOKEN/);
  return { status, output, org };
}

const posted = (org) =>
  org.calls
    .filter((call) => call.method === "POST")
    .map((call) => JSON.parse(call.options.body).events);

describe("tools/replay/cli.mjs", () => {
  test("replays the demo in batches of 200, in order, and matches the expected file", async () => {
    const { status, output, org } = await run([DEMO]);
    assert.equal(status, 0, output);
    const batches = posted(org);
    assert.deepEqual(
      batches.map((batch) => batch.length),
      [200, 172]
    );
    assert.deepEqual(batches.flat(), read("fixtures/demo.json").events);
    assert.match(output, /ACCEPTED\s+336/);
    assert.match(output, /DUPLICATE\s+34/);
    assert.match(output, /REJECTED\s+2/);
    assert.match(output, /STALE\s+17/);
    assert.match(output, /Matches demo\.expected\.json/);
  });

  test("a second replay is all duplicates and still matches", async () => {
    const first = await run([DEMO]);
    const second = await run([DEMO], first.org);
    assert.equal(second.status, 0, second.output);
    assert.match(second.output, /ACCEPTED\s+0\n/);
    assert.match(second.output, /DUPLICATE\s+370/);
  });

  test("the demo payment matches its own expected file", async () => {
    const first = await run([DEMO]);
    const payment = await run([path("fixtures/demo-payment.json")], first.org);
    assert.equal(payment.status, 0, payment.output);
  });

  test("waits for the subscriber before it compares", async () => {
    const { status, output } = await run([DEMO], createFakeOrg({ customers, waiting: 6 }));
    assert.equal(status, 0, output);
    assert.match(output, /Waiting for the subscriber/);
  });

  test("fails when the subscriber never finishes", async () => {
    const { status, output } = await run([DEMO], createFakeOrg({ customers, waiting: 10_000 }));
    assert.equal(status, 1);
    assert.match(output, /still waiting for the subscriber/);
  });

  test("exits with 1 and names the difference when a balance does not match", async () => {
    const directory = mkdtempSync(join(tmpdir(), "replay-test-"));
    try {
      const expected = read("fixtures/demo.expected.json");
      expected.invoices[0].openBalance += 1;
      const changed = join(directory, "changed.json");
      writeFileSync(changed, JSON.stringify(expected));
      const { status, output } = await run([DEMO, "--expected", changed]);
      assert.equal(status, 1);
      assert.match(output, /Invoice INV-D0001: openBalance is 12500, expected 12501/);
    } finally {
      rmSync(directory, { recursive: true, force: true });
    }
  });

  test("points to setup.sh when the customers were never loaded", async () => {
    const { status, output } = await run([DEMO], createFakeOrg({ customers: [] }));
    assert.equal(status, 1);
    assert.match(output, /Every event was rejected.*setup\.sh/);
  });

  test("searches for a customer", async () => {
    const { status, output } = await run(["--find", "AR-D001"]);
    assert.equal(status, 0, output);
    assert.match(output, /AR-D001\s+Sample\s+Hold/);
  });

  test("explains its arguments, without signing in", async () => {
    for (const args of [[], ["--nonsense"], [DEMO, "extra"]]) {
      const { status, output } = await run(args, undefined, {
        connect: async () => assert.fail("must not sign in")
      });
      assert.equal(status, 2, args.join(" "));
      assert.match(output, /Usage:/);
    }
  });

  test("fails before signing in when the fixture or its expected file cannot be read", async () => {
    const { status, output } = await run([path("fixtures/none.json")], undefined, {
      connect: async () => assert.fail("must not sign in")
    });
    assert.equal(status, 1);
    assert.match(output, /Replay failed: .*none\.json/);
  });

  test("reports a failed sign-in", async () => {
    const { status, output } = await run([DEMO], undefined, {
      connect: async () => {
        throw new Error("Login failed (400) invalid_grant");
      }
    });
    assert.equal(status, 1);
    assert.match(output, /Replay failed: Login failed/);
  });
});
