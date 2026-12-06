# ADR 0019: The user that calculates CPQ quotes may read the price rules

- Status: Accepted
- Date: 2026-12-05

## Context

With one active price rule in a new scratch org, every call to the CPQ Quote API failed, for any
quote: `SBSecurityException: You do not have read permission for field Conditions Met on object Price
Rule`. The user who made the call could read that field. The org assigns the package's
`CPQIntegrationUserPermSetGroup` to Salesforce's platform integration user (user type
`CloudIntegrationUser`), and that group holds no permission sets, so the failing check was taken to
be that user's. Granting that user access, one object at a time, made the same calculation succeed,
which confirms it.

The package setting that decides who calculates ("Use Integration User for Calculations") is in a
protected custom setting. A script cannot read or change it, and the group is managed: adding a
package permission set to it was refused for licence reasons.

## Decision

`scripts/cpq/load-catalog.sh` gives the platform integration user, before it loads a rule:

1. the permission set licence `SalesforceCPQ_CPQStandardPerm`, and
2. `CPQ_Calculation_Rules_Read` (in `cpq-app/`): read on `SBQQ__PriceRule__c`,
   `SBQQ__PriceCondition__c`, `SBQQ__PriceAction__c`, `SBQQ__SummaryVariable__c` and
   `SBQQ__LookupQuery__c` with their fields, and read on `Product2`. No write access.

## Options not taken

| Option | Why not |
|---|---|
| The package's full CPQ permission sets for that user | The licence refuses them (Visualforce pages, other objects), and they grant far more than reading rules |
| Switching the package setting off in the browser | A manual step; the org must come from one command |
| Loading the rule as inactive | The rule would be decoration, and no golden quote could show it |

## Consequences

- One of the four CPQ Standard licences in the org goes to the platform integration user.
- The permission set lists the fields of package 262.4. A new rule feature that reads another object
  fails with the same exception, naming it; add that object here.
- This was found by trying it. No Salesforce document was found that states which permissions the
  calculating user needs.
