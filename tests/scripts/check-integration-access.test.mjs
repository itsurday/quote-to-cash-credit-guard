import { test, describe } from "node:test";
import assert from "node:assert/strict";
import {
  adminCommand,
  findAccessProblems,
  findCaseProblems,
  findIntakeProblems,
  findProcessingProblems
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

describe("findProcessingProblems", () => {
  const processed = () => ({
    event: { Status__c: "APPLIED", Reason__c: null },
    invoices: [{ Status__c: "Paid", CreatedBy: { Username: "integration@example.com" } }],
    integrationUser: "integration@example.com"
  });

  test("accepts an applied event whose invoice the integration user created", () => {
    assert.deepEqual(findProcessingProblems(processed()), []);
  });

  test("reports an event that was not applied, with the reason", () => {
    const outcome = processed();
    outcome.event = { Status__c: "FAILED", Reason__c: "PROCESSING_ERROR: boom" };
    outcome.invoices = [];
    assert.match(findProcessingProblems(outcome).join(), /FAILED.*boom.*invoice/);
  });

  test("reports a subscriber that runs as another user", () => {
    const outcome = processed();
    outcome.invoices[0].CreatedBy.Username = "autoproc@00d";
    assert.match(findProcessingProblems(outcome).join(), /ran as autoproc@00d/);
  });
});

describe("findCaseProblems", () => {
  const user = "integration@example.com";
  const opened = () => ({
    expected: "open",
    integrationUser: user,
    cases: [
      {
        IsClosed: false,
        EntitlementId: "550000000000001",
        Owner: { Name: "Collections", Type: "Queue" },
        CreatedBy: { Username: user }
      }
    ],
    milestones: [{ CompletionDate: null }, { CompletionDate: null }]
  });
  const closed = () => {
    const outcome = opened();
    outcome.expected = "closed";
    outcome.cases[0].IsClosed = true;
    for (const milestone of outcome.milestones) milestone.CompletionDate = "2026-12-05T00:00:00Z";
    return outcome;
  };

  test("accepts a queued case with its entitlement and two running milestones", () => {
    assert.deepEqual(findCaseProblems(opened()), []);
  });

  test("accepts a closed case with both milestones completed", () => {
    assert.deepEqual(findCaseProblems(closed()), []);
  });

  test("reports a missing case", () => {
    const outcome = opened();
    outcome.cases = [];
    assert.match(findCaseProblems(outcome).join(), /Expected 1 case.*found 0/);
  });

  test("reports a case outside the queue, without entitlement, made by someone else", () => {
    const outcome = opened();
    outcome.cases[0] = {
      IsClosed: false,
      EntitlementId: null,
      Owner: { Name: "Some Person", Type: "User" },
      CreatedBy: { Username: "autoproc@00d" }
    };
    outcome.milestones = [];
    const problems = findCaseProblems(outcome).join();
    assert.match(problems, /Some Person/);
    assert.match(problems, /no entitlement/);
    assert.match(problems, /autoproc@00d/);
    assert.match(problems, /2 milestones.*found 0/);
  });

  test("reports a case and a milestone that stayed open after payment", () => {
    const outcome = closed();
    outcome.cases[0].IsClosed = false;
    outcome.milestones[1].CompletionDate = null;
    const problems = findCaseProblems(outcome).join();
    assert.match(problems, /still open/);
    assert.match(problems, /1 milestone.*not completed/);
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
