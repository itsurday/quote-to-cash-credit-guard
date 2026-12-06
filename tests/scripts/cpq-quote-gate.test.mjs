// The credit gate on a CPQ quote (ADR 0021): configuration in cpq-app, deployed only to the CPQ org.
// No org is needed.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { fileURLToPath } from "node:url";
import { injectApprovers } from "../../scripts/approval-process.mjs";

const root = new URL("../../", import.meta.url);
const read = (path) => readFileSync(new URL(path, root), "utf8");
const QUOTE = "cpq-app/main/default/objects/SBQQ__Quote__c";
const PROCESS =
  "config/approval-process-cpq/approvalProcesses/SBQQ__Quote__c.Finance_Credit_Approval.approvalProcess";
const GATE_FIELDS = [
  "Account_Credit_Status__c",
  "Account_Past_Due_Amount__c",
  "Needs_Finance_Approval__c",
  "Finance_Approval_Status__c",
  "Finance_Approval_Current__c",
  "Finance_Reviewed_Net_Amount__c",
  "Finance_Reviewed_Credit_Status__c"
];

const files = (directory) =>
  readdirSync(directory).flatMap((name) => {
    const path = join(directory, name);
    return statSync(path).isDirectory() ? files(path) : [path];
  });

describe("the main org source", () => {
  test("does not mention a CPQ object, so it deploys without the package", () => {
    const offenders = files(fileURLToPath(new URL("force-app", root))).filter((path) =>
      /SBQQ__/.test(readFileSync(path, "utf8"))
    );
    assert.deepEqual(offenders, []);
  });
});

describe("the fields on the CPQ quote", () => {
  const field = (name) => read(`${QUOTE}/fields/${name}.field-meta.xml`);

  test("exist, one file each", () => {
    for (const name of GATE_FIELDS) assert.ok(field(name), name);
  });

  test("read the account's credit position from the quote's account", () => {
    assert.match(field("Account_Credit_Status__c"), /TEXT\(SBQQ__Account__r\.Credit_Status__c\)/);
    assert.match(field("Account_Past_Due_Amount__c"), /SBQQ__Account__r\.Past_Due_Amount__c/);
  });

  test("need Finance for Watch, Hold or a discount over the policy limit", () => {
    const xml = field("Needs_Finance_Approval__c");
    assert.match(xml, /Credit_Policy__mdt\.Default\.Max_Discount_Percent__c/);
    assert.match(xml, /SBQQ__CustomerDiscount__c/);
    assert.match(xml, /SBQQ__AverageCustomerDiscount__c/);
    assert.match(xml, /&quot;Watch&quot;/);
    assert.match(xml, /&quot;Hold&quot;/);
  });

  test("count an approval as current only for the amount and credit status Finance saw", () => {
    const xml = field("Finance_Approval_Current__c");
    assert.match(xml, /&quot;Approved&quot;/);
    assert.match(xml, /SBQQ__NetAmount__c = Finance_Reviewed_Net_Amount__c/);
    assert.match(xml, /Finance_Reviewed_Credit_Status__c = &quot;Hold&quot;/);
  });

  test("keep the decision in a restricted picklist", () => {
    assert.match(field("Finance_Approval_Status__c"), /<restricted>true<\/restricted>/);
  });
});

describe("the validation rule on the CPQ quote", () => {
  const rule = () => read(`${QUOTE}/validationRules/Finance_Hold_Gate.validationRule-meta.xml`);

  test("blocks Accepted on a Hold account without a current approval, new records included", () => {
    assert.match(rule(), /<active>true<\/active>/);
    assert.match(rule(), /SBQQ__Account__r\.Credit_Status__c, &quot;Hold&quot;/);
    assert.match(rule(), /SBQQ__Status__c, &quot;Accepted&quot;/);
    assert.match(rule(), /ISNEW\(\)/);
    assert.match(rule(), /NOT\(Finance_Approval_Current__c\)/);
  });

  test("says credit hold, like the rule on a standard Quote", () => {
    assert.match(rule(), /<errorMessage>[^<]*credit hold[^<]*<\/errorMessage>/);
  });
});

describe("the approval process", () => {
  const template = () => read(PROCESS);

  test("enters on the same condition as the standard Quote process, from the CPQ quote", () => {
    const standard = read(
      "config/approval-process/approvalProcesses/Quote.Finance_Credit_Approval.approvalProcess"
    );
    assert.match(template(), /<field>SBQQ__Quote__c\.Needs_Finance_Approval__c<\/field>/);
    assert.match(template(), /<field>SBQQ__Quote__c\.Finance_Approval_Current__c<\/field>/);
    for (const part of ["FirstResponse", "<name>Finance_Review</name>", "<active>true</active>"]) {
      assert.ok(standard.includes(part) && template().includes(part), part);
    }
  });

  test("takes its approvers by the same placeholder, so the same script renders it", () => {
    const xml = injectApprovers(template(), {
      result: { records: [{ Assignee: { Username: "a@example.com" } }] }
    });
    assert.match(xml, /<name>a@example\.com<\/name>/);
  });

  test("does not use Advanced Approvals", () => {
    const everything = [
      template(),
      ...files(fileURLToPath(new URL("cpq-app", root))).map((p) => readFileSync(p, "utf8"))
    ].join("\n");
    assert.doesNotMatch(everything, /sbaa/i);
  });

  test("has a workflow that writes the decision and keeps what Finance saw", () => {
    const xml = read("cpq-app/main/default/workflows/SBQQ__Quote__c.workflow-meta.xml");
    for (const status of ["Pending", "Approved", "Rejected", "Not Submitted"]) {
      assert.ok(xml.includes(`<literalValue>${status}</literalValue>`), status);
    }
    assert.match(xml, /<formula>SBQQ__NetAmount__c<\/formula>/);
    assert.match(xml, /TEXT\(SBQQ__Account__r\.Credit_Status__c\)/);
  });
});

describe("access to the gate fields", () => {
  const set = () =>
    read("cpq-app/main/default/permissionsets/CPQ_Quote_Credit_Read.permissionset-meta.xml");

  test("is read-only on every gate field, so nobody can forge a decision", () => {
    for (const name of GATE_FIELDS) {
      assert.match(
        set(),
        new RegExp(
          `<fieldPermissions>\\s*<editable>false</editable>\\s*<field>SBQQ__Quote__c\\.${name}</field>\\s*<readable>true</readable>`
        ),
        name
      );
    }
    assert.doesNotMatch(set(), /<editable>true</);
  });

  test("is written up in docs/security.md", () => {
    assert.ok(read("docs/security.md").includes("CPQ_Quote_Credit_Read"));
    assert.ok(read("docs/security.md").includes("CPQ quote gate"));
  });
});

describe("scripts/setup-cpq.sh", () => {
  test("configures the CPQ quote gate after the catalogue", () => {
    const script = read("scripts/setup-cpq.sh");
    assert.ok(script.indexOf("load-catalog.sh") < script.indexOf("configure-quote-gate.sh"));
    assert.ok(existsSync(new URL("scripts/cpq/configure-quote-gate.sh", root)));
  });
});
