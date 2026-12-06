# ADR 0022: A read-only credit panel as one LWC and one Apex controller

- Status: Accepted
- Date: 2026-12-06

## Context

A rep or collections agent needs the credit status, the past-due amount, the open invoices and the
latest AR events on the Account and Quote pages, without opening four lists.

## Decision

- **One Lightning web component `creditPanel`** built from standard base components only
  (`lightning-card`, `lightning-badge`, `lightning-datatable`, `lightning-formatted-*`). It has no
  edit action. The Account and Quote record pages (`Credit_Account_Record_Page`,
  `Credit_Quote_Record_Page`) place it in the sidebar; the object `View` action override makes them the
  default pages.
- **One Apex controller `CreditPanelController`**: `with sharing`, `@AuraEnabled(cacheable=true)`,
  queries only through selectors, all `WITH USER_MODE`. It accepts an Account or a Quote Id (a quote
  is resolved to its account) and returns one `Panel` object, so the page makes one call.
  A Quote Id the user cannot read, or an Id of another object, gives an `AuraHandledException` with a
  readable message; the component shows it.
- **Imperative call, not `@wire`.** One call on load shows loading, data and error states in plain
  code, and Jest mocks a promise without a wire adapter. `cacheable=true` stays, so Lightning Data
  Service may cache the answer.
- **AR events follow the existing security model** ([ADR 0011](0011-record-access.md)): `AR_Event__c`
  is private integration data that only admins and the integration user read. The controller checks
  `isAccessible()` and returns `eventsVisible = false`; the panel then says the events are for
  administrators. We did not widen access to raw events (their payload may hold more than the panel
  shows) just to fill a list. A later change may add a read-only view object for events.
- **Sales reps get read on four `Invoice__c` fields** in `Sales_Rep_Credit_Read`. The invoice number is
  required, so it needs no field grant. Invoices are public read, so the account's own sharing still
  decides what a rep sees: the controller starts from the account.
- **ESLint 9, not 10.** `@salesforce/eslint-config-lwc` needs `@babel/eslint-parser`, which crashes
  on ESLint 10 (`scopeManager.addGlobals`). The project uses ESLint 9 until Salesforce supports 10.
  Prettier uses its `lwc` parser for LWC templates, because the default HTML parser quotes `{binding}`
  values and breaks them.

## Consequences

- Jest (`npm run test:unit`) tests the component with a mocked Apex call; Apex tests use
  `System.runAs` for a rep.
- A new field on the panel needs the selector, the permission set and `docs/security.md` changed
  together.
