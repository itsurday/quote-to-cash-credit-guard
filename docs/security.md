# Security and sharing

Covers the week-1 MVP: data model, access, REST intake, event subscriber, quote gate, collections
cases, health views and the replay tooling. Synthetic data only.

## Org-wide defaults

| Object | Internal default | Why |
|---|---|---|
| Account | Private | Credit data is on the account. A rep sees only accounts shared with them |
| Contact | Controlled by parent (the scratch org's default) | Follows the account |
| Case, Opportunity | Private | Salesforce requires this once accounts are private |
| `AR_Event__c` | Private | Raw integration data. The integration user owns it; otherwise only admins see it |
| `Outbound_Message__c` | Public read/write | Reps own the deals that create it and the integration user must see every row. Object permission, held only by `AR_Integration` and `AR_Admin`, keeps everyone else out ([ADR 0023](adr/0023-transactional-outbox-pull.md)) |
| `Invoice__c` | Public read only | The integration user owns every invoice. Object permission decides who reads, and only some permission sets grant it ([ADR 0011](adr/0011-record-access.md)) |

## How people get access to AR customers

Criteria sharing rules share every account that has an `AR_Customer_Id__c` with a public group.

| Group | Access to AR customer accounts | Members |
|---|---|---|
| `AR_Integration_Access` | Read and edit | The integration user, added by `setup.sh` |
| `Collections_Account_Access` | Read | Collections agents, added by an admin (`setup.sh` adds you). The group is also the member of the `Collections` queue and receives the collections cases |
| `Finance_Account_Access` | Read | Finance approvers, added by an admin |

An owner-based sharing rule also lets `Finance_Account_Access` read every opportunity, and so every
quote: Finance must see what it decides on, whoever owns it.

A permission set grants object and field access, **not records**. A new collections agent or finance
approver needs both the permission set and the group.

## Who can see and change what

R = read, C = create, E = edit, D = delete, `-` = nothing added. "Admin" is the user who runs
`setup.sh` and holds `AR_Admin` and `Finance_Approver`; the System Administrator profile also has View All Data and Modify
All Data.

| Data | Sales rep (`Sales_Rep_Credit_Read`) | Collections (`Collections_Agent`) | Finance (`Finance_Approver`) | Integration (`AR_Integration`) | Admin (`AR_Admin`) |
|---|---|---|---|---|---|
| Account records visible | Own and otherwise shared | AR customers | AR customers | AR customers | All |
| `Credit_Status__c`, `Past_Due_Amount__c`, `Credit_Hold__c` | R | R | R | R E | R E |
| `AR_Customer_Id__c` | R | R | R | R | R E |
| Account name and owner | From the rep's profile | R | R | R (a validation rule blocks changes) | From profile |
| `Invoice__c` | R (four fields, for the credit panel) | R | R | R C E | R C E D |
| `AR_Event__c` | - | - | - | R C E (own records) | R C E D |
| `AR_Signal__e` | - | - | - | R C | From profile |
| `Outbound_Message__c` | - | - | - | R E (not Payload) | R C E D |
| Case | From the rep's profile | R E (collections cases) | - | - (the Flow creates them, see below) | From profile |
| `Case.Invoice__c` | - | R | - | - | R E |
| `Case.EntitlementId`, `Entitlement` | From profile | R | - | - | `EntitlementId` R |
| `Credit_Policy__mdt` | - | - | R | R | R |
| Opportunity, Quote | From the rep's profile | - | R | - | From profile |
| Quote credit and Finance approval fields | R | - | R | - | R |

No project permission set grants View All, Modify All, View All Data or Modify All Data. Tests check
this twice: on the XML (`tests/scripts/metadata.test.mjs`) and in the org (`SecurityModelTest`).

A rep who owns an account can edit its ordinary fields through their profile, but not the credit
fields: no profile is granted access to them.

## The integration user

| Property | Value |
|---|---|
| Licence | Salesforce Integration, with the Salesforce API Integration permission set licence |
| Profile | Minimum Access - API Only Integrations: no screen login, no object access of its own |
| Permission sets | `AR_Integration` only |
| Sign-in | OAuth 2.0 JWT bearer through the `AR_Replay_App` External Client App ([ADR 0010](adr/0010-external-client-app.md)) |
| Who may use the app | Only users pre-authorised through `AR_Integration` |

`AR_Integration` needs object Edit on Account to set the credit fields. That also makes the standard
fields `Name` and `OwnerId` writable, and field-level security cannot close them. The custom
permission `AR_Fields_Only` and the validation rule `AR_Integration_Edits_AR_Fields_Only` do.

## The REST entry point

Only `AR_Integration` grants the Apex class `ArEventResource`. A system administrator can also call it.

| Class | Sharing keyword | Why |
|---|---|---|
| `ArEventResource` | `with sharing` (`global`, as Apex REST requires) | The request runs with the signed-in user's record access |
| `ArEventIntakeService` | `with sharing` | Events are accepted only for customers the caller can see; any other is `UNKNOWN_CUSTOMER` |
| `ArEventValidator` | `inherited sharing` | Reads no records |
| `AccountSelector` | `inherited sharing` | The caller decides sharing; the query is `WITH USER_MODE` |

Nothing here runs in system mode: the query and the insert are in user mode, and the publish needs
Create on `AR_Signal__e`. The input is untrusted: every property is type and pattern checked, unknown
properties are refused, a batch holds at most 200 events, and an error answer carries no internal
message.

## The event subscriber

`ArSignalTrigger` runs as the integration user, not as Automated Process
(`PlatformEventSubscriberConfig`, rendered per org by `setup.sh`, [ADR 0013](adr/0013-subscriber-design.md)).
It therefore has exactly the access in the table above.

| Class | Sharing keyword | Why |
|---|---|---|
| `ArSignalTriggerHandler`, `InvoiceLedgerService` | `with sharing` | Works only on what the subscriber's user can see |
| `CreditPolicyService` | `with sharing` | An account that is not shared is reported, not written |
| `ArEventSelector`, `InvoiceSelector` | `inherited sharing` | The caller decides sharing; queries are `WITH USER_MODE` |

Nothing runs in system mode. A signal carries only an event key: publishing one cannot put data in the
ledger, it can only ask for a stored `ACCEPTED` event to be applied. Payloads are validated again
when read, because a stored event can be edited. An event for one customer cannot change another
customer's invoice.

`Test.getEventBus().deliver()` runs the trigger as Automated Process in tests, so the delivered tests
give that user a copy of the integration grants. The live check proves the real running user.

## Quote gate

Configuration only ([ADR 0014](adr/0014-quote-gate.md)). No permission set grants edit on any quote
gate field, to anyone: the formulas are calculated and the approval process writes the rest.

| A rep tries to | What stops it |
|---|---|
| Change the account's credit status or past-due amount | Field-level security |
| Mark a quote approved, on create or later | Field-level security |
| Approve their own submission | Only the named approvers (and an administrator) may decide |
| Accept or sync a Hold quote without approval, or create it as accepted | Validation rules on Quote and Opportunity |
| Reprice after approval, also through the synced opportunity | The approval is no longer current, so the same rules refuse the change |
| Use an approval given before the account went on Hold | The approval keeps the credit status Finance saw |
| Accept on a good account, then move the opportunity to a held one | Validation rule `Finance_Hold_Account_Move` |

`QuoteGateTest` proves each row as a `System.runAs` sales rep with the Standard User profile.

Left open, and accepted:

- Only Hold blocks. A quote that needs Finance because of Watch or discount can still be accepted
  without it.
- The discount tested is the quote's overall discount. One deeply discounted line among full-price
  lines can stay under the limit. A price lowered in `UnitPrice` instead of `Discount` is not counted
  as a discount at all.
- A quote accepted or synced before the account went on Hold stays so. Its next change is refused,
  but nothing reopens it, and the opportunity can still be closed.
- An approval covers amounts and credit status, not dates, terms or addresses, and a growing past-due
  amount does not void it.
- Only accepting and syncing are gated. A quote can still be written to PDF or sent.
- A rep who creates a second, unrelated account for the same customer escapes the credit status.
- A person who holds `Finance_Approver` can approve their own quote, and an administrator can approve
  any. In a new scratch org one person is rep, Finance and admin.

## CPQ quote gate

Configuration only ([ADR 0021](adr/0021-cpq-quote-credit-gate.md)), in the CPQ org. It repeats the
[quote gate](#quote-gate) on `SBQQ__Quote__c`: `Finance_Hold_Gate` refuses status Accepted for a Hold
account without a current approval, and the approval process `SBQQ__Quote__c.Finance_Credit_Approval`
asks the holders of `Finance_Approver`.

| Permission set | Grants |
|---|---|
| `CPQ_Quote_Credit_Read` (`cpq-app/`) | Read, never edit, on the seven gate fields of `SBQQ__Quote__c`: `Account_Credit_Status__c`, `Account_Past_Due_Amount__c`, `Needs_Finance_Approval__c`, `Finance_Approval_Status__c`, `Finance_Approval_Current__c`, `Finance_Reviewed_Net_Amount__c`, `Finance_Reviewed_Credit_Status__c` |

A rep cannot change the account's credit status or past-due amount, and cannot write the approval
fields: no permission set grants edit on them. `CpqQuoteGateTest` proves this as a `System.runAs` sales
rep, with the other rows of the quote gate table that apply (hold accepted without approval, as new,
after a rejection, after a hold that came later).

Left open, and accepted: a Hold quote can still be made primary (synced to the opportunity), only
status Accepted is gated; a discount on lines, without the average being calculated, is not tested.

## Collections cases

Configuration only ([ADR 0015](adr/0015-collections-cases.md)). Cases are private. An agent reaches a
collections case through the `Collections` queue while it waits there, and through the sharing rule
`Collections_Cases` (read and edit, record type Collections) after someone takes it. A case that is
paid before anyone takes it moves to the `Collections Settled` queue, which has the same members
([ADR 0017](adr/0017-settled-cases-leave-the-routing-queue.md)).
`CollectionsFlowTest` proves that an agent in the group sees the case, its entitlement and its timers,
and that a holder of the permission set outside the group sees nothing.

The two Flows are record-triggered, so they run in system context: the integration user creates cases
and entitlements and completes milestones through them **without any permission on those objects**.
What a sender can influence is small: the case holds the account and invoice the ledger already
accepted, and a subject built from the invoice number, which the intake validates.

Left open, and accepted:

- Anyone who may edit a case can give it the Collections record type, which shares it with the team.
- An agent can complete a milestone or close a case while the invoice is still past due.
- Omni-Channel presence follows the permission set; there is no separate supervisor role.

## The replay CLI and the demo data

`tools/replay` runs with the integration user's access and nothing more: it posts events and reads
`AR_Event__c`, `Invoice__c` and `Account`. Only identifiers that match the contract go into its SOQL,
and every SOSL reserved character in a search term is escaped. It prints no token. It sends whatever
fixture file it is given to the org in `.secrets/`, so use it with synthetic data only.

`scripts/apex/reset-demo.apex` runs as the admin and deletes only records of the synthetic keys
(`INV-D`, `INV-X`, `AR-D`). `scripts/check-demo.sh`, and so `verify-local.sh`, runs it first: do not
use those prefixes for anything you want to keep.

## CPQ catalogue (optional org)

Only the CPQ org gets `cpq-app/`: one custom field, `QTC_Key__c`, on the product, price book entry and
CPQ configuration objects that `data/cpq/` fills, and the `CPQ_Catalog_Admin` permission set, which
grants read and edit on those fields and nothing else
([ADR 0018](adr/0018-cpq-catalogue-upsert-by-external-id.md)). Object access comes from the CPQ
package's own permission sets. `scripts/cpq/load-catalog.sh` runs as the admin who set up the org,
assigns the set to that user, activates the standard price book and upserts the records in user
context through the REST API. The key is a label, not a secret.

### The user that calculates quotes

CPQ runs part of a calculation as Salesforce's **platform integration user**, which a new org does not
let read price rules. The load script gives that user a CPQ Standard permission set licence (one of
four in the org) and `CPQ_Calculation_Rules_Read`: read on price rules, conditions, actions, summary
variables and lookup queries (all records of those, with their package fields) and read on products.
No create, edit, delete or system permission
([ADR 0019](adr/0019-cpq-calculating-user-access.md)). CPQ org only.

## Health views

The **AR Events** tab (shown by `AR_Admin`), its list views and the **AR Integration Health** report
add no access: they show only the events the viewer can already read. Events are private and owned by
the integration user, so in practice an administrator with View All Data sees them all, and a holder
of `AR_Admin` alone does not. The report folder is not shared with other users by this project.

`scripts/apex/demo-quote.apex` runs as the admin. It adds a synthetic product, price and discounted
quote for the customer `AR-D001`, activates the standard price book, and deletes only the quote it
made before.

## Secrets

The first run of `setup.sh` creates a key pair in `.secrets/` (ignored by Git). The private key never
leaves the machine; only the certificate goes to the org. The org generates the consumer key, which
is written to `.secrets/ar-integration.connection.json`. Nothing secret is committed, and the script
prints neither the key nor an access token.

## How it is verified

| Check | Command | Proves |
|---|---|---|
| Static metadata checks | `npm test` | Permission sets, sharing settings and the OAuth policy as committed |
| Persona tests | `bash scripts/run-apex-tests.sh` | `System.runAs` as each persona in user mode: what is allowed and what is refused, the quote gate included |
| Live access check | `node scripts/check-integration-access.mjs` | The real integration user: JWT sign-in, sharing rule on a committed record, refusals, one event posted twice to the endpoint, and that event applied by the subscriber as the integration user |

Criteria sharing rules run after a commit, so Apex tests cannot exercise them. The persona tests share
their records with the group by hand; the live check proves the integration rule itself. The
collections and finance rules have the same shape but no live check yet.

## Open items and accepted risks

- An unexpected platform error (a governor limit, a missing grant) is not caught by the endpoint:
  Salesforce rolls the request back and answers 500 with its own message, which can name classes and
  fields. Only a signed-in user with access to the class sees it.
- No size limit applies below the platform's own. A request with very large values can run out of
  heap and fail as a whole, every time it is sent.
- Stored payloads, rejected ones included, are kept as received and have no retention rule. A sender
  that keeps sending different bad payloads adds rows; the app sets no rate limit of its own beyond
  the org's API limits.
- A `FAILED` reason holds the platform's error message, which can name fields and record IDs. Only
  users who can read `AR_Event__c` see it.
- An event the integration user cannot see, because an admin posted it, stays `ACCEPTED`
  ([ADR 0013](adr/0013-subscriber-design.md)).
- The integration user owns the events it creates and may edit them, including their status. There is
  no separate immutable audit log.
- An admin can add anyone to the three groups. Group membership is not in source control.
- The certificate is self-signed and valid for one year. To rotate it, delete
  `.secrets/ar-integration.*` and run `setup.sh` again.

## The outbox

`OutboxResource` (`GET /ar/v1/outbox`, `POST /ar/v1/outbox/ack`) is granted only by `AR_Integration`
([ADR 0023](adr/0023-transactional-outbox-pull.md)). New fields on `Outbound_Message__c`: `Payload__c`
(integration read only), `Next_Attempt_At__c` and `Last_Error__c` (read, edit). `Message_Key__c`,
`Type__c`, `Status__c` and `Attempts__c` are required, so every user with the object permission has them.

| Class | Sharing keyword | Why |
|---|---|---|
| `OutboxResource` | `with sharing` (`global`) | Runs with the integration user's access |
| `OutboxService` | `with sharing` | Reads and updates in user mode |
| `OpportunityTriggerHandler` | `without sharing` | The rep who closes the deal cannot read the outbox; the message must still be made and carry the same facts. It writes only `Outbound_Message__c` |
| `OutboxSelector` | `inherited sharing` | Outbox reads `WITH USER_MODE`; `existingKeys` and `forInvoiceRequest` are `WITH SYSTEM_MODE` for the trigger, reason in the class |

The ack body is untrusted: at most 200 items, `result` must be SENT or FAILED, errors are cut to 255
characters, and a bad item gets an error on its own result.

## Knowledge articles

Three synthetic how-to articles on `Knowledge__kav`, record type `Collections_How_To` ([ADR 0024](adr/0024-knowledge-articles.md)).

| Item | Access |
|---|---|
| `Knowledge__kav` object, record type `Collections_How_To`, field `Steps__c` | `Collections_Agent`: read only. No other permission set grants it |
| Apex class `CollectionsHowToController` (how-to list) | `Collections_Agent` only; the class is `with sharing` and its query is `WITH USER_MODE` |
| Knowledge User checkbox on the user | Needed to see articles. `setup.sh` sets it for the setup user; an admin sets it for other agents |
| Creating or publishing articles | Done by `scripts/apex/knowledge-articles.apex` as the setup user. No project permission set grants create |

