# ADR 0011: Record access through criteria sharing rules and public groups

- Status: Accepted
- Date: 2026-12-04

## Context

Accounts are private. The integration user, collections agents and finance approvers must reach AR
customers they do not own, without View All or Modify All.

## Options

1. View All / Modify All on Account. Rejected: it opens every account, AR customer or not.
2. A role hierarchy placing these users above the sales roles. Access then follows the org chart.
3. Criteria sharing rules on `AR_Customer_Id__c` to one public group per audience. Chosen.
4. Apex managed sharing. Code where configuration is enough (ADR 0001).

## Decision

- Three groups: integration (edit), collections (read), finance (read). The rule criterion is that
  `AR_Customer_Id__c` is not blank.
- `Invoice__c` is public read only. Its records belong to the integration user, and an invoice's
  audience is the set of people with object Read, which only the AR permission sets grant.
  `Invoice__c` looks up to Account instead of being a detail of it, as the data model specifies.
- `AR_Event__c` is private.
- Object Edit on Account opens `Name` and `OwnerId` too. A custom permission and a validation rule
  keep the integration to the AR fields.
- A fifth permission set, `AR_Admin`, gives the person running the project access to the new fields.
  Deployed fields reach no profile, and Apex runs in user mode by default.

## Consequences

- Onboarding a collections agent or finance approver takes a permission set **and** a group.
- A user with object Read on `Invoice__c` sees all invoices, including those of accounts not shared
  with them. Reps get no such permission.
- Sharing rules apply after commit, so Apex tests cannot prove them. A live check does for the
  integration rule.
