import { test, describe } from "node:test";
import assert from "node:assert/strict";
import {
  adminCommand,
  findAccessProblems,
  findIntakeProblems
} from "../../scripts/check-integration-access.mjs";

const CREDIT = ["Credit_Hold__c", "Credit_Status__c", "Past_Due_Amount__c"];
const field = (name, updateable) => ({ name, updateable, custom: true });
const asDesigned = () => ({
  event: { createable: true, deletable: false },
  account: {
    createable: false,
    deletable: false,
    fields: [...CREDIT.map((name) => field(name, true)), field("AR_Customer_Id__c", false)]
  }
});

describe("scripts/check-integration-access.mjs", () => {
  test("builds an admin command for a plain org alias", () => {
    assert.equal(
      adminCommand("org list", "my-org.1"),
      'sf org list --target-org "my-org.1" --json'
    );
  });

  test("refuses an org alias that a shell would interpret", () => {
    for (const alias of ['x" && echo hi', "a b", "$(id)", ""]) {
      assert.throws(() => adminCommand("org list", alias), /org alias/);
    }
  });

  test("accepts the designed access", () => {
    assert.deepEqual(findAccessProblems(asDesigned()), []);
  });

  test("reports delete or create rights it should not have", () => {
    const access = asDesigned();
    access.event.deletable = true;
    access.account.createable = true;
    assert.equal(findAccessProblems(access).length, 2);
  });

  test("reports an editable custom account field outside the credit fields", () => {
    const access = asDesigned();
    access.account.fields.at(-1).updateable = true;
    assert.match(findAccessProblems(access).join(), /AR_Customer_Id__c/);
  });

  test("reports a credit field it cannot edit", () => {
    const access = asDesigned();
    access.account.fields[0].updateable = false;
    assert.match(findAccessProblems(access).join(), /Credit_Hold__c/);
  });
});

describe("findIntakeProblems", () => {
  const answer = (status) => ({ results: [{ index: 0, eventId: "e1", status }] });

  test("accepts a new event followed by a duplicate", () => {
    assert.deepEqual(findIntakeProblems(answer("ACCEPTED"), answer("DUPLICATE")), []);
  });

  test("reports an event the second post accepts again", () => {
    const problems = findIntakeProblems(answer("ACCEPTED"), answer("ACCEPTED"));
    assert.equal(problems.length, 1);
    assert.match(problems[0], /second post.*DUPLICATE.*ACCEPTED/i);
  });

  test("reports a first post that is not accepted, with the reason", () => {
    const rejected = { results: [{ status: "REJECTED", reason: "UNKNOWN_CUSTOMER" }] };
    const problems = findIntakeProblems(rejected, answer("DUPLICATE"));
    assert.match(problems[0], /first post.*REJECTED.*UNKNOWN_CUSTOMER/i);
  });
});
