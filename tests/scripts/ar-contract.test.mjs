// The JSON schema is the contract the sender reads; the Apex enforces it. No org is needed to
// notice that one changed without the other.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(`../../${path}`, import.meta.url), "utf8");
const apex = (name) => read(`force-app/main/default/classes/${name}.cls`);

const schema = JSON.parse(read("docs/api/ar-events.schema.json"));
const { event, identifier, money } = schema.$defs;
const quoted = (text) => `'${text}'`;

describe("docs/api/ar-events.schema.json", () => {
  test("the batch limit is the one the service enforces", () => {
    assert.match(
      apex("ArEventIntakeService"),
      new RegExp(`MAX_EVENTS = ${schema.properties.events.maxItems};`)
    );
  });

  test("the validator knows every property and event type, and no other type", () => {
    const source = apex("ArEventValidator");
    for (const name of Object.keys(event.properties)) {
      assert.ok(source.includes(quoted(name)), name);
    }
    const types = source.match(/'(INVOICE|PAYMENT|CREDIT)_[A-Z_]+'/g) ?? [];
    assert.deepEqual([...new Set(types)].sort(), event.properties.type.enum.map(quoted).sort());
  });

  test("the validator uses the schema patterns and limits", () => {
    const source = apex("ArEventValidator");
    for (const pattern of [event.properties.eventId.pattern, identifier.pattern]) {
      // The anchors are implied: Pattern.matches tests the whole value.
      assert.ok(source.includes(quoted(pattern.slice(1, -1))), pattern);
    }
    assert.ok(source.includes(String(money.maximum)), "money maximum");
    assert.ok(source.includes(String(event.properties.sequence.maximum)), "sequence maximum");
  });

  test("every intake class is listed as critical", () => {
    const { classes } = JSON.parse(read("config/critical-classes.json"));
    for (const name of [
      "ArEventResource",
      "ArEventIntakeService",
      "ArEventValidator",
      "AccountSelector"
    ]) {
      assert.ok(classes.includes(name), name);
    }
  });
});
