import { test } from "node:test";
import assert from "node:assert/strict";
import { createOrg } from "../../tools/cpq-golden/sf.mjs";

test("an org alias with shell characters is refused", () => {
  assert.throws(() => createOrg({ alias: "qtc-cpq & calc" }), /Not a valid org alias/);
  assert.doesNotThrow(() =>
    createOrg({ alias: "qtc-cpq", run: () => ({ status: 0, stdout: "{}" }) })
  );
});
