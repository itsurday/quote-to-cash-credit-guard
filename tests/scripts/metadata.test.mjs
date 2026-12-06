// Static checks on the committed metadata. They need no org, so they run on every change.
import { test, describe } from "node:test";
import assert from "node:assert/strict";
import { existsSync, readdirSync, readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const root = new URL("../../force-app/main/default/", import.meta.url);
const read = (path) => readFileSync(new URL(path, root), "utf8");
const exists = (path) => existsSync(new URL(path, root));
const list = (path) => readdirSync(fileURLToPath(new URL(path, root)));

// The metadata is flat XML, so a tag reader is enough and adds no dependency.
const blocks = (xml, tag) =>
  [...xml.matchAll(new RegExp(`<${tag}>([\\s\\S]*?)</${tag}>`, "g"))].map((match) => match[1]);
const value = (xml, tag) => blocks(xml, tag)[0]?.trim();

const field = (object, name) => read(`objects/${object}/fields/${name}.field-meta.xml`);

const PERMISSION_SETS = [
  "AR_Admin",
  "AR_Integration",
  "Collections_Agent",
  "Finance_Approver",
  "Sales_Rep_Credit_Read"
];
const CREDIT_FIELDS = [
  "Account.Credit_Hold__c",
  "Account.Credit_Status__c",
  "Account.Past_Due_Amount__c"
];

const permissionSet = (name) => read(`permissionsets/${name}.permissionset-meta.xml`);
const fieldGrants = (name) =>
  blocks(permissionSet(name), "fieldPermissions").map((block) => ({
    field: value(block, "field"),
    readable: value(block, "readable") === "true",
    editable: value(block, "editable") === "true"
  }));
const objectGrants = (name) =>
  Object.fromEntries(
    blocks(permissionSet(name), "objectPermissions").map((block) => [
      value(block, "object"),
      {
        create: value(block, "allowCreate") === "true",
        read: value(block, "allowRead") === "true",
        edit: value(block, "allowEdit") === "true",
        delete: value(block, "allowDelete") === "true"
      }
    ])
  );
const editable = (name) => fieldGrants(name).filter((grant) => grant.editable);

describe("data model", () => {
  for (const [object, name] of [
    ["AR_Event__c", "Event_Key__c"],
    ["Invoice__c", "Invoice_Number__c"],
    ["Account", "AR_Customer_Id__c"]
  ]) {
    test(`${object}.${name} is a unique external ID`, () => {
      const xml = field(object, name);
      assert.equal(value(xml, "unique"), "true");
      assert.equal(value(xml, "externalId"), "true");
    });
  }

  test("event status holds exactly the five states of the design", () => {
    const names = blocks(field("AR_Event__c", "Status__c"), "value").map((block) =>
      value(block, "fullName")
    );
    assert.deepEqual(names, ["ACCEPTED", "APPLIED", "STALE", "REJECTED", "FAILED"]);
  });

  test("the signal is a high-volume event published after commit", () => {
    const xml = read("objects/AR_Signal__e/AR_Signal__e.object-meta.xml");
    assert.equal(value(xml, "eventType"), "HighVolume");
    assert.equal(value(xml, "publishBehavior"), "PublishAfterCommit");
  });

  test("a case can point at an invoice", () => {
    assert.equal(value(field("Case", "Invoice__c"), "referenceTo"), "Invoice__c");
  });

  test("the default credit policy sets all three limits", () => {
    const xml = read("customMetadata/Credit_Policy.Default.md-meta.xml");
    const names = blocks(xml, "values").map((block) => value(block, "field"));
    assert.deepEqual(names.sort(), [
      "Hold_Past_Due_Amount__c",
      "Max_Discount_Percent__c",
      "Watch_Past_Due_Amount__c"
    ]);
  });
});

describe("sharing", () => {
  test("accounts are private", () => {
    const xml = read("objects/Account/Account.object-meta.xml");
    assert.equal(value(xml, "sharingModel"), "Private");
    assert.equal(value(xml, "externalSharingModel"), "Private");
  });

  // Salesforce requires both once accounts are private.
  for (const object of ["Case", "Opportunity"]) {
    test(`${object} records are private`, () => {
      const xml = read(`objects/${object}/${object}.object-meta.xml`);
      assert.equal(value(xml, "sharingModel"), "Private");
    });
  }

  test("account sharing rules cover only AR customers, and only integration may edit", () => {
    const rules = blocks(
      read("sharingRules/Account.sharingRules-meta.xml"),
      "sharingCriteriaRules"
    );
    const levels = Object.fromEntries(
      rules.map((rule) => [value(rule, "group"), value(rule, "accessLevel")])
    );
    assert.deepEqual(levels, {
      AR_Integration_Access: "Edit",
      Collections_Account_Access: "Read",
      Finance_Account_Access: "Read"
    });
    for (const rule of rules) {
      assert.equal(value(rule, "field"), "AR_Customer_Id__c");
      assert.equal(value(rule, "operation"), "notEqual");
    }
  });

  test("groups named by the sharing rules exist", () => {
    for (const group of [
      "AR_Integration_Access",
      "Collections_Account_Access",
      "Finance_Account_Access"
    ]) {
      assert.ok(exists(`groups/${group}.group-meta.xml`), group);
    }
  });
});

describe("OAuth app", () => {
  const app = (path) =>
    readFileSync(new URL(`../../config/external-client-app/${path}`, import.meta.url), "utf8");

  test("only users pre-authorised by the integration permission set may use it", () => {
    const xml = app("extlClntAppOauthPolicies/AR_Replay_App_oauth_defaultPolicy.ecaOauthPlcy");
    assert.equal(value(xml, "permittedUsersPolicyType"), "AdminApprovedPreAuthorized");
    assert.equal(value(xml, "commaSeparatedPermissionSet"), "AR_Integration");
    assert.equal(value(xml, "isClientCredentialsFlowEnabled"), "false");
  });

  test("no certificate or consumer key is committed", () => {
    const xml = app("extlClntAppGlobalOauthSets/AR_Replay_App_glbl.ecaGlblOauth");
    assert.equal(value(xml, "certificate"), "__CERTIFICATE__");
    assert.doesNotMatch(xml, /consumerKey|consumerSecret>/);
  });
});

describe("permission sets", () => {
  test("the folder holds exactly the expected permission sets", () => {
    const names = list("permissionsets/")
      .map((file) => file.replace(".permissionset-meta.xml", ""))
      .sort();
    assert.deepEqual(names, PERMISSION_SETS);
  });

  for (const name of PERMISSION_SETS) {
    test(`${name} grants no View All or Modify All of any kind`, () => {
      const xml = permissionSet(name);
      assert.doesNotMatch(
        xml,
        /<(viewAllRecords|modifyAllRecords|viewAllFields)>\s*true\s*</,
        "object-wide access"
      );
      assert.doesNotMatch(xml, /<name>\s*(ViewAll|ModifyAll)\w*\s*</, "system-wide access");
    });
  }

  test("a sales rep can read the credit fields and edit nothing", () => {
    const grants = fieldGrants("Sales_Rep_Credit_Read");
    for (const name of CREDIT_FIELDS) {
      assert.ok(grants.find((grant) => grant.field === name)?.readable, `${name} readable`);
    }
    for (const grant of Object.values(objectGrants("Sales_Rep_Credit_Read"))) {
      assert.deepEqual(grant, { create: false, read: true, edit: false, delete: false });
    }
  });

  for (const name of ["Collections_Agent", "Finance_Approver", "Sales_Rep_Credit_Read"]) {
    test(`${name} cannot edit any credit or AR field`, () => {
      assert.deepEqual(editable(name), []);
    });
  }

  test("the integration can create events, delete nothing and edit only AR fields", () => {
    const objects = objectGrants("AR_Integration");
    assert.deepEqual(Object.keys(objects).sort(), [
      "AR_Event__c",
      "AR_Signal__e",
      "Account",
      "Invoice__c",
      "Outbound_Message__c"
    ]);
    assert.equal(objects.AR_Event__c.create, true);
    assert.equal(objects.Account.create, false);
    for (const grant of Object.values(objects)) assert.equal(grant.delete, false);

    const accountFields = editable("AR_Integration")
      .map((grant) => grant.field)
      .filter((name) => name.startsWith("Account."))
      .sort();
    assert.deepEqual(accountFields, CREDIT_FIELDS);
    for (const grant of fieldGrants("AR_Integration")) {
      assert.match(grant.field, /^(AR_Event__c|Invoice__c|Account|Outbound_Message__c)\.\w+__c$/);
    }
  });

  // Object Edit on Account also opens standard fields that field security cannot close.
  test("a validation rule stops the integration renaming or transferring accounts", () => {
    const granted = blocks(permissionSet("AR_Integration"), "customPermissions").map((block) =>
      value(block, "name")
    );
    assert.deepEqual(granted, ["AR_Fields_Only"]);
    assert.ok(exists("customPermissions/AR_Fields_Only.customPermission-meta.xml"));
    const rule = read(
      "objects/Account/validationRules/AR_Integration_Edits_AR_Fields_Only.validationRule-meta.xml"
    );
    assert.equal(value(rule, "active"), "true");
    const formula = value(rule, "errorConditionFormula");
    for (const part of ["$Permission.AR_Fields_Only", "ISCHANGED(Name)", "ISCHANGED(OwnerId)"]) {
      assert.ok(formula.includes(part), part);
    }
  });

  test("the integration may call the two REST entry points and no other class", () => {
    const granted = blocks(permissionSet("AR_Integration"), "classAccesses")
      .filter((block) => value(block, "enabled") === "true")
      .map((block) => value(block, "apexClass"));
    assert.deepEqual(granted, ["ArEventResource", "OutboxResource"]);
  });

  test("every optional custom field is readable by the admin permission set", () => {
    const readable = new Set(fieldGrants("AR_Admin").map((grant) => grant.field));
    for (const object of ["AR_Event__c", "Invoice__c", "Account", "Case"]) {
      for (const file of list(`objects/${object}/fields/`)) {
        const name = file.replace(".field-meta.xml", "");
        // Required fields take no field permission; Salesforce rejects the deploy.
        if (value(field(object, name), "required") === "true") continue;
        assert.ok(readable.has(`${object}.${name}`), `${object}.${name}`);
      }
    }
  });
});

describe("the quote gate", () => {
  const QUOTE_FIELDS = [
    "Account_Credit_Status__c",
    "Account_Past_Due_Amount__c",
    "Needs_Finance_Approval__c",
    "Finance_Approval_Status__c",
    "Finance_Approval_Current__c",
    "Finance_Reviewed_Subtotal__c",
    "Finance_Reviewed_Total__c",
    "Finance_Reviewed_Credit_Status__c"
  ];

  // Only the approval process writes the decision. A grant of edit anywhere would let someone forge it.
  test("no permission set may edit a quote gate field", () => {
    for (const name of PERMISSION_SETS) {
      const forged = editable(name).filter((grant) => grant.field.startsWith("Quote."));
      assert.deepEqual(forged, [], name);
    }
  });

  for (const name of ["Sales_Rep_Credit_Read", "Finance_Approver", "AR_Admin"]) {
    test(`${name} reads every quote gate field`, () => {
      const readable = fieldGrants(name)
        .filter((grant) => grant.readable)
        .map((grant) => grant.field);
      const missing = QUOTE_FIELDS.filter((wanted) => !readable.includes(`Quote.${wanted}`));
      assert.deepEqual(missing, []);
    });
  }

  for (const [object, layout] of [
    ["Quote", "Quote-Quote Layout"],
    ["Account", "Account-Account Layout"]
  ]) {
    test(`the ${object} layout shows credit fields read-only`, () => {
      const items = blocks(read(`layouts/${layout}.layout-meta.xml`), "layoutItems");
      const credit = items.filter((item) =>
        /Credit|Past_Due|Finance/.test(value(item, "field") ?? "")
      );
      assert.ok(credit.length >= 2, "credit fields are on the layout");
      for (const item of credit) assert.equal(value(item, "behavior"), "Readonly", item);
    });
  }
});

describe("collections", () => {
  const flow = (name) => read(`flows/${name}.flow-meta.xml`);

  for (const [name, status] of [
    ["Collections_Case_On_Past_Due", "Past_Due"],
    ["Collections_Case_Close_On_Paid", "Paid"]
  ]) {
    test(`${name} is active and runs when an invoice becomes ${status}`, () => {
      const xml = flow(name);
      assert.equal(value(xml, "status"), "Active");
      const start = value(xml, "start");
      assert.equal(value(start, "object"), "Invoice__c");
      assert.equal(value(start, "recordTriggerType"), "CreateAndUpdate");
      assert.equal(value(start, "triggerType"), "RecordAfterSave");
      assert.equal(value(start, "doesRequireRecordChangedToMeetCriteria"), "true");
      assert.equal(value(value(start, "filters"), "field"), "Status__c");
      assert.equal(value(value(start, "filters"), "stringValue"), status);
    });

    // A swallowed fault would leave a past-due invoice with no case and nobody told.
    test(`${name} hides no fault`, () => {
      assert.doesNotMatch(flow(name), /<faultConnector>/);
    });
  }

  const process = () => read("entitlementProcesses/Collections SLA.entitlementProcess-meta.xml");

  test("the SLA gives 4 business hours to first contact and 5 business days to resolution", () => {
    const minutes = Object.fromEntries(
      blocks(process(), "milestones").map((block) => [
        value(block, "milestoneName"),
        Number(value(block, "minutesToComplete"))
      ])
    );
    assert.deepEqual(minutes, { "First Contact": 240, Resolution: 5 * 8 * 60 });
    assert.equal(value(process(), "active"), "true");
  });

  test("the business hours the SLA names are eight hours, Monday to Friday", () => {
    const hours = blocks(read("settings/BusinessHours.settings-meta.xml"), "businessHours").find(
      (block) => value(block, "name") === value(process(), "businessHours")
    );
    assert.ok(hours, "the process names business hours that are in source");
    for (const day of ["monday", "tuesday", "wednesday", "thursday", "friday"]) {
      assert.equal(value(hours, `${day}StartTime`), "09:00:00.000Z");
      assert.equal(value(hours, `${day}EndTime`), "17:00:00.000Z");
    }
    for (const day of ["saturday", "sunday"]) {
      assert.equal(value(hours, `${day}StartTime`), undefined);
    }
  });

  test("the queue takes cases, is routed, and has the collections group as members", () => {
    const queue = read("queues/Collections.queue-meta.xml");
    assert.equal(value(value(queue, "queueSobject"), "sobjectType"), "Case");
    assert.equal(value(queue, "queueRoutingConfig"), "Collections_Routing");
    assert.equal(value(queue, "publicGroup"), "Collections_Account_Access");
  });

  test("routing pushes to the most available agent through the case channel", () => {
    const routing = read("queueRoutingConfigs/Collections_Routing.queueRoutingConfig-meta.xml");
    assert.equal(value(routing, "routingModel"), "MOST_AVAILABLE");
    const channel = read("serviceChannels/Collections_Case.serviceChannel-meta.xml");
    assert.equal(value(channel, "relatedEntityType"), "Case");
    const available = read(
      "servicePresenceStatuses/Collections_Available.servicePresenceStatus-meta.xml"
    );
    assert.equal(value(available, "channel"), "Collections_Case");
  });

  test("a collections agent may use both presence statuses", () => {
    const granted = blocks(permissionSet("Collections_Agent"), "servicePresenceStatusAccesses")
      .filter((block) => value(block, "enabled") === "true")
      .map((block) => value(block, "servicePresenceStatus"))
      .sort();
    assert.deepEqual(granted, ["Collections_Available", "Collections_Away"]);
  });

  test("the assignment rule sends collections cases to the queue", () => {
    const rules = read("assignmentRules/Case.assignmentRules-meta.xml");
    const rule = blocks(rules, "assignmentRule").find((block) => value(block, "active") === "true");
    const entry = value(rule, "ruleEntry");
    assert.equal(value(entry, "assignedTo"), "Collections");
    assert.equal(value(entry, "assignedToType"), "Queue");
    assert.match(value(entry, "value"), /Collections/);
  });

  test("an agent reaches collections cases after they leave the queue", () => {
    const rule = value(read("sharingRules/Case.sharingRules-meta.xml"), "sharingCriteriaRules");
    assert.equal(value(rule, "accessLevel"), "Edit");
    assert.equal(value(rule, "group"), "Collections_Account_Access");
    assert.equal(value(rule, "field"), "RecordTypeId");
    assert.equal(value(rule, "value"), "Collections");
  });
});

describe("the collections agent's screen", () => {
  test("the console app carries the Omni-Channel widget and the agent may open it", () => {
    const app = read("applications/Collections_Console.app-meta.xml");
    assert.equal(value(app, "utilityBar"), "Collections_Console_UtilityBar");
    const bar = read("flexipages/Collections_Console_UtilityBar.flexipage-meta.xml");
    assert.equal(value(bar, "componentName"), "runtime_service_omnichannel:omniWidget");
    const visible = blocks(permissionSet("Collections_Agent"), "applicationVisibilities").map(
      (block) => value(block, "application")
    );
    assert.deepEqual(visible, ["Collections_Console"]);
  });

  test("the case layout shows the invoice, the entitlement and the milestones", () => {
    const layout = read("layouts/Case-Case Layout.layout-meta.xml");
    const fields = blocks(layout, "field");
    for (const name of ["Invoice__c", "EntitlementId"]) assert.ok(fields.includes(name), name);
    assert.ok(blocks(layout, "relatedList").includes("RelatedCaseMilestoneList"));
  });
});

describe("AR Integration Health", () => {
  const listView = (name) => read(`objects/AR_Event__c/listViews/${name}.listView-meta.xml`);

  test("one list view shows what needs a person: rejected and failed events, with the reason", () => {
    const xml = listView("Needs_Attention");
    assert.equal(value(xml, "filterScope"), "Everything");
    const filter = value(xml, "filters");
    assert.equal(value(filter, "field"), "Status__c");
    assert.equal(value(filter, "operation"), "equals");
    assert.equal(value(filter, "value"), "REJECTED,FAILED");
    assert.ok(blocks(xml, "columns").includes("Reason__c"));
  });

  test("another list view shows the stale events", () => {
    const filter = value(listView("Stale"), "filters");
    assert.equal(value(filter, "value"), "STALE");
  });

  test("the report counts all events by status, over all time", () => {
    const xml = read("reports/AR_Integration/AR_Integration_Health.report-meta.xml");
    assert.equal(value(xml, "reportType"), "CustomEntity$AR_Event__c");
    assert.equal(value(value(xml, "groupingsDown"), "field"), "AR_Event__c.Status__c");
    assert.equal(value(xml, "scope"), "organization");
    assert.equal(value(value(xml, "timeFrameFilter"), "interval"), "INTERVAL_CUSTOM");
    assert.ok(blocks(xml, "field").includes("AR_Event__c.Reason__c"));
    assert.ok(exists("reports/AR_Integration.reportFolder-meta.xml"));
  });

  test("the admin can open the events from a tab", () => {
    assert.ok(exists("tabs/AR_Event__c.tab-meta.xml"));
    const tabs = Object.fromEntries(
      blocks(permissionSet("AR_Admin"), "tabSettings").map((block) => [
        value(block, "tab"),
        value(block, "visibility")
      ])
    );
    assert.equal(tabs.AR_Event__c, "Visible");
  });
});
