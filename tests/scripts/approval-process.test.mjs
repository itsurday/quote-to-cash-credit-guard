// The Finance approval process is a template: its approvers are usernames, which differ per org.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { injectApprovers } from "../../scripts/approval-process.mjs";

const TEMPLATE = new URL(
  "../../config/approval-process/approvalProcesses/Quote.Finance_Credit_Approval.approvalProcess",
  import.meta.url
);
const template = () => {
  assert.ok(existsSync(TEMPLATE), "the approval process template is committed");
  return readFileSync(TEMPLATE, "utf8");
};

const query = (...usernames) => ({
  result: { records: usernames.map((Username) => ({ Assignee: { Username } })) }
});
const approvers = (xml) =>
  [...xml.matchAll(/<approver>\s*<name>([^<]+)<\/name>\s*<type>user<\/type>\s*<\/approver>/g)].map(
    (match) => match[1]
  );

describe("injectApprovers", () => {
  test("asks every Finance approver and takes the first answer", () => {
    const xml = injectApprovers(template(), query("a@example.com", "b@example.com"));
    assert.deepEqual(approvers(xml), ["a@example.com", "b@example.com"]);
    assert.match(xml, /<whenMultipleApprovers>FirstResponse<\/whenMultipleApprovers>/);
    assert.doesNotMatch(xml, /__APPROVERS__/);
  });

  test("escapes a username for XML", () => {
    const xml = injectApprovers(template(), query("o'neil&co@example.com"));
    assert.deepEqual(approvers(xml), ["o&apos;neil&amp;co@example.com"]);
  });

  test("keeps a dollar sign in a username as it is", () => {
    const xml = injectApprovers(template(), query("a$&b@example.com"));
    assert.deepEqual(approvers(xml), ["a$&amp;b@example.com"]);
  });

  test("refuses an org without a Finance approver", () => {
    assert.throws(
      () => injectApprovers(template(), query()),
      /no active user with Finance_Approver/
    );
  });

  test("refuses more approvers than one step can hold", () => {
    const many = Array.from({ length: 26 }, (_, index) => `u${index}@example.com`);
    assert.throws(() => injectApprovers(template(), query(...many)), /at most 25/);
  });

  test("refuses a template without the placeholder", () => {
    assert.throws(() => injectApprovers("<x/>", query("a@example.com")), /placeholder/);
  });
});

describe("the committed approval process", () => {
  test("is active and enters only for a quote that needs a new decision", () => {
    assert.match(template(), /<active>true<\/active>/);
    // Criteria items, because an entry formula may not reach a field that reads custom metadata.
    const criteria = [
      ...template().matchAll(
        /<field>Quote\.(\w+)<\/field>\s*<operation>equals<\/operation>\s*<value>(\w+)<\/value>/g
      )
    ];
    assert.deepEqual(
      criteria.map((match) => `${match[1]}=${match[2]}`),
      ["Needs_Finance_Approval__c=True", "Finance_Approval_Current__c=False"]
    );
  });

  test("unlocks the quote after either decision", () => {
    assert.match(template(), /<finalApprovalRecordLock>false<\/finalApprovalRecordLock>/);
    assert.match(template(), /<finalRejectionRecordLock>false<\/finalRejectionRecordLock>/);
  });

  test("names no user", () => {
    assert.doesNotMatch(template(), /<type>user<\/type>/);
  });
});
