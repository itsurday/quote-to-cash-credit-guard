# Security and sharing

Status: data model, access, the REST intake and the event subscriber are built. Quote approval and
collections routing are not built yet; their access is added with them.

## Org-wide defaults

| Object | Internal default | Why |
|---|---|---|
| Account | Private | Credit data is on the account. A rep sees only accounts shared with them |
| Contact | Controlled by parent (the scratch org's default) | Follows the account |
| Case, Opportunity | Private | Salesforce requires this once accounts are private |
| `AR_Event__c` | Private | Raw integration data. The integration user owns it; otherwise only admins see it |
| `Invoice__c` | Public read only | The integration user owns every invoice. Object permission decides who reads, and only some permission sets grant it ([ADR 0011](adr/0011-record-access.md)) |

## How people get access to AR customers

Criteria sharing rules share every account that has an `AR_Customer_Id__c` with a public group.

| Group | Access to AR customer accounts | Members |
|---|---|---|
| `AR_Integration_Access` | Read and edit | The integration user, added by `setup.sh` |
| `Collections_Account_Access` | Read | Collections agents, added by an admin |
| `Finance_Account_Access` | Read | Finance approvers, added by an admin |

A permission set grants object and field access, **not records**. A new collections agent or finance
approver needs both the permission set and the group.

## Who can see and change what

R = read, C = create, E = edit, D = delete, `-` = nothing added. "Admin" is the user who runs
`setup.sh` and holds `AR_Admin`; the System Administrator profile also has View All Data and Modify
All Data.

| Data | Sales rep (`Sales_Rep_Credit_Read`) | Collections (`Collections_Agent`) | Finance (`Finance_Approver`) | Integration (`AR_Integration`) | Admin (`AR_Admin`) |
|---|---|---|---|---|---|
| Account records visible | Own and otherwise shared | AR customers | AR customers | AR customers | All |
| `Credit_Status__c`, `Past_Due_Amount__c`, `Credit_Hold__c` | R | R | R | R E | R E |
| `AR_Customer_Id__c` | R | R | R | R | R E |
| Account name and owner | From the rep's profile | R | R | R (a validation rule blocks changes) | From profile |
| `Invoice__c` | - | R | R | R C E | R C E D |
| `AR_Event__c` | - | - | - | R C E (own records) | R C E D |
| `AR_Signal__e` | - | - | - | R C | From profile |
| Case | From the rep's profile | R E (records: see open items) | - | - | From profile |
| `Case.Invoice__c` | - | R | - | - | R E |
| `Credit_Policy__mdt` | - | - | R | R | R |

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

## Secrets

The first run of `setup.sh` creates a key pair in `.secrets/` (ignored by Git). The private key never
leaves the machine; only the certificate goes to the org. The org generates the consumer key, which
is written to `.secrets/ar-integration.connection.json`. Nothing secret is committed, and the script
prints neither the key nor an access token.

## How it is verified

| Check | Command | Proves |
|---|---|---|
| Static metadata checks | `npm test` | Permission sets, sharing settings and the OAuth policy as committed |
| Persona tests | `bash scripts/run-apex-tests.sh` | `System.runAs` as each persona in user mode: what is allowed and what is refused |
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
- No permission set or sharing rule yet decides which **cases** a collections agent sees. Cases are
  private; the collections queue arrives with the Service Cloud work.
- The integration user owns the events it creates and may edit them, including their status. There is
  no separate immutable audit log.
- An admin can add anyone to the three groups. Group membership is not in source control.
- The certificate is self-signed and valid for one year. To rotate it, delete
  `.secrets/ar-integration.*` and run `setup.sh` again.
