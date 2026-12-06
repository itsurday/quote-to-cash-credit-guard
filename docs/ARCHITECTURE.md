# Architecture

This document describes the design from the approved spec. The week-1 MVP is built. Of the week-2
items, the CPQ catalogue is built in a separate org (ADR 0018, 0019). The credit panel component,
golden quotes, outbound messages and knowledge articles are not.

## Problem

A company sells advertising and software to thousands of business customers. Sales works in the CRM.
Invoices, payments, credit limits and collections live in an accounts-receivable (AR) platform. When
the two are not connected, a sales rep can quote a customer that is already past due. An integration
between them usually fails in dull, expensive ways: a retried message counts a payment twice, a late
message moves a paid invoice back to past due, or an unknown customer is silently dropped.

## Components and data flow

```
 [AR replay CLI (Node)]   fixtures/*.json  (duplicates, out-of-order, unknown customer)
        | HTTPS, OAuth 2.0 JWT bearer (integration user, AR_Integration permission set)
        v
 POST /services/apexrest/ar/v1/events      ArEventResource -> ArEventIntakeService
        |  validate -> insert AR_Event__c, unique Event_Key__c (ADR 0012)        [idempotency 1]
        |  new rows only -> publish AR_Signal__e (publish after commit)
        |  response per event: ACCEPTED | DUPLICATE | REJECTED(reason)
        v
 AR_Signal__e trigger (runs as the integration user, batch 200)
        |  InvoiceLedgerService: lock Invoice__c rows, apply only if sequence > Last_Sequence__c,
        |      else mark the AR_Event__c STALE                                    [idempotency 2]
        |  CreditPolicyService: recompute Account.Credit_Status__c and Past_Due_Amount__c
        |  checkpoint each event; retry on row-lock errors, at most 3 times, then FAILED
        v
 Invoice__c / Account changes
        |-> Flow: invoice Past_Due -> Collections case + entitlement, owned by the
        |        Collections queue -> Omni-Channel pushes it to an available agent
        |-> Flow: invoice Paid -> close the case, complete the case milestones
        '-> Quote formula fields -> approval process entry criteria + validation rule
```

| Component | Kind | Responsibility |
|---|---|---|
| `tools/replay` | Node CLI | Plays the AR system: sends fixtures, prints a summary, compares balances; SOSL customer lookup |
| `data/cpq/`, `scripts/cpq/load-catalog.sh`, `cpq-app/` | Data, script, metadata | CPQ org only: bundle, discount schedule and price rule, upserted by external ID (ADR 0018) |
| `scripts/generate-data.mjs` | Node script | Seeded synthetic customers, event stream and expected result (ADR 0016) |
| `ArEventResource` | Apex REST | Contract only: parse, call the service, serialise per-event results |
| `ArEventIntakeService` | Apex | Validate, deduplicate by unique key, publish signals for new events |
| `AR_Signal__e` | Platform event | Separates intake from processing |
| `ArSignalTrigger`, `ArSignalTriggerHandler` | Apex | Take delivery, retry collisions, record failures, set checkpoints (ADR 0013) |
| `InvoiceLedgerService` | Apex | Apply events to invoices in order, under a row lock |
| `CreditPolicyService` | Apex | Derive credit status from `Credit_Policy__mdt` |
| `ArEventValidator` | Apex | The event rules of `docs/api/ar-events.schema.json` |
| `selectors/` | Apex | All SOQL, in user mode |
| AR Events tab, list views, AR Integration Health report | Configuration | Shows stale, rejected and failed events with their reasons |
| Quote formulas, approval process, validation rules | Configuration | Quote gate: Finance decides for Watch, Hold or a large discount; a Hold quote cannot be accepted or synced without it (ADR 0014) |
| Flows, entitlement process, queue, assignment rule, Omni-Channel, console app | Configuration | Collections case lifecycle, SLA and routing (ADR 0015) |

## Layers

Dependencies point inward, from the edge to the rules:

1. **Entry points** (`ArEventResource`, triggers and their handlers) translate input. No business rules.
2. **Services** hold the rules: validation, ordering, credit calculation.
3. **Selectors** hold queries. Services do not write inline SOQL.
4. **Configuration** (approvals, Flows, SLAs, routing) reacts to record changes that services make.

See [ADR 0005](adr/0005-code-structure-and-layering.md).

## Data model

| Object | Key fields |
|---|---|
| `AR_Event__c` | `Event_Key__c` (unique external ID), type, customer ID, invoice number, sequence, payload, status (`ACCEPTED`, `APPLIED`, `STALE`, `REJECTED`, `FAILED`), reason |
| `Invoice__c` | `Invoice_Number__c` (unique external ID), account, amount, open balance, due date, status, `Last_Sequence__c` |
| `Account` | `AR_Customer_Id__c` (unique external ID), `Credit_Status__c`, `Past_Due_Amount__c`, `Credit_Hold__c` |
| `Case` | lookup to `Invoice__c` |
| `Credit_Policy__mdt` | Watch and Hold thresholds, maximum discount without Finance approval |

Who can see and change each of these: [security.md](security.md).

## Integration points

| Point | Direction | Contract |
|---|---|---|
| `POST /services/apexrest/ar/v1/events` | AR to Salesforce | Versioned URL, up to 200 events per call, partial success, [JSON schema](api/ar-events.schema.json) |
| `AR_Signal__e` | Inside Salesforce | High-volume platform event, published after commit, delivered at least once |
| OAuth 2.0 JWT bearer | AR to Salesforce | External Client App, dedicated API-only integration user, least-privilege permission set |

### Intake answers

| Answer | Meaning | What the sender does |
|---|---|---|
| 200, `ACCEPTED` | Stored, and a signal is queued | Nothing |
| 200, `DUPLICATE` | This `eventId` is already stored; nothing changed | Nothing |
| 200, `REJECTED` `INVALID_PAYLOAD` or `UNKNOWN_CUSTOMER` | Recorded with the reason, not processed. The `eventId` stays free | Fix the data and send again |
| 400, 404 | The body is not a batch of 1 to 200 events, or the path is wrong. Nothing stored | Fix the request |
| 503 | The batch could not be stored or signalled. Nothing stored | Send the same batch again |

One request costs one query, one insert and one publish, whatever its size.

### What an event does to the ledger

| Event | Invoice | Account |
|---|---|---|
| `INVOICE_ISSUED` | Sets amount, due date and balance; `Open` | Credit recalculated |
| `INVOICE_PAST_DUE` | Sets the balance; `Past_Due` | Credit recalculated |
| `PAYMENT_APPLIED` | Sets the balance; a past-due invoice stays past due | Credit recalculated |
| `CREDIT_HOLD_SET`, `CREDIT_HOLD_RELEASED` | Sets the balance | Sets or clears `Credit_Hold__c`; recalculated |

An open balance of 0 always makes the invoice `Paid`. `Past_Due_Amount__c` is the sum of the open
balances of the past-due invoices. The status is `Hold` when the hold flag is set or that sum reaches
the hold threshold, `Watch` when it reaches the watch threshold, otherwise `Good`.

The ledger itself costs five queries and at most three writes per delivery, whatever its size. The
collections Flows run inside the invoice write and add their own, also independent of the size: five
queries and two writes when invoices go past due and need a new entitlement.

The AR side must send, per event, a unique `eventId`, a per-invoice `sequence`, and the invoice's
**absolute** open balance after the event. The design depends on this (ADR 0002).

## The quote gate

```
 rep saves quote -> formulas read the account's credit status and the discount
   Submit -> Finance_Credit_Approval (approvers: holders of Finance_Approver)
     submit: status Pending, keep subtotal, total and credit status
     approve / reject / recall: status field update
 accept or sync, account on Hold
   -> allowed only while Finance_Approval_Current__c (approved, and nothing it covered has changed)
```

No Apex runs here; `QuoteGateTest` exercises it as a sales rep. See
[ADR 0014](adr/0014-quote-gate.md).

In the CPQ org the same gate is repeated on `SBQQ__Quote__c` (fields, approval process, validation
rule), deployed from `cpq-app/` only; no Apex reads quotes, so there is no `QuoteSource` interface.
`CpqQuoteGateTest` exercises it. See [ADR 0021](adr/0021-cpq-quote-credit-gate.md).

## Credit panel

```
 Account or Quote page -> creditPanel (LWC, read-only)
   -> CreditPanelController.load(recordId)   with sharing, cacheable
        Quote Id -> QuoteSelector -> its account
        AccountSelector, InvoiceSelector (10 open), ArEventSelector (10 newest)   all WITH USER_MODE
   <- one Panel: status, past due, invoices, events, eventsVisible
```

AR events are returned only to users who may read `AR_Event__c`. See
[ADR 0022](adr/0022-credit-panel.md).

## Outbound invoice requests (outbox)

```
 Opportunity -> Closed Won
   -> OpportunityTrigger -> OpportunityTriggerHandler    same transaction
        OutboxSelector (existing keys, deal facts)        system mode, reason in the class
        upsert Outbound_Message__c on Message_Key__c      PENDING
 AR system polls
   GET  /ar/v1/outbox?limit=50   -> OutboxResource -> OutboxService.pending   due PENDING/FAILED
   POST /ar/v1/outbox/ack        -> OutboxService.acknowledge                 SENT / FAILED (backoff 1,2,4,8 min) / DEAD at 5
```

See [ADR 0023](adr/0023-transactional-outbox-pull.md).

## Collections cases

```
 invoice becomes Past_Due, no open collections case
   -> find or create the account's entitlement (process "Collections SLA")
   -> case: record type Collections, owner = Collections queue, two milestones start
   -> Omni-Channel: pending routing request -> pushed to an agent who is Available -> accepted
 invoice becomes Paid
   -> complete open milestones -> close the case
   -> still owned by the Collections queue: move to Collections Settled (nothing left to push)
```

| Milestone | Target, in business time (09:00 to 17:00, Monday to Friday, America/Chicago) |
|---|---|
| First Contact | 4 hours; the agent completes it |
| Resolution | 5 days (40 hours); completed when the invoice is paid |

No Apex runs here; `CollectionsFlowTest` covers the paths, and the live access check proves them with
the integration user on committed records. See [ADR 0015](adr/0015-collections-cases.md) and
[ADR 0017](adr/0017-settled-cases-leave-the-routing-queue.md).

## Quality attributes

| Attribute | Scenario | How the design meets it |
|---|---|---|
| Correct under retries | The same batch sent 3 times leaves balances unchanged | Insert under a unique external ID; only new rows publish; the ledger also checks the sequence |
| Ordering | `PAYMENT_APPLIED` (sequence 3) arrives before `INVOICE_PAST_DUE` (sequence 2): the invoice ends Paid | Per-invoice `Last_Sequence__c` guard under `FOR UPDATE`; stale events are kept and marked |
| Throughput and limits | 2,000 events in 10 calls of 200, no limit exceptions | Bulk services (one query and one DML per collection), high-volume platform event |
| Failure visibility | An unknown customer or a failed event is never silent | `REJECTED` and `FAILED` rows with a reason; an "AR Integration Health" list view and report |
| Security | Reps cannot change credit data | Private sharing, dedicated integration user, field-level security, `WITH USER_MODE` |
| Testability | Critical classes at 90% or more; duplicate and out-of-order cases asserted | `Test.getEventBus().deliver()`, `System.runAs` persona tests, CI coverage gate |
| Changeability | Finance changes a threshold without a code change | Custom metadata for the credit policy; approvals and SLAs are configuration |

## Key trade-offs

| Decision | Options | Chosen | Cost |
|---|---|---|---|
| Intake | Process in the REST call / store and publish an event / Bulk API upsert | Store and publish | One more hop; results are eventually consistent (seconds) |
| Idempotency | SOQL "exists?" check / upsert / insert on a unique external ID | Insert; an upsert overwrites the stored event | Needs a key from the sender. A SOQL check lets two parallel requests both pass |
| Case creation | Apex / record-triggered Flow | Flow | Flow logic needs its own tests and naming rules |
| Credit thresholds | Constants / custom setting / custom metadata | Custom metadata | Changes go through deployment |
| CPQ | Own pricing engine / standard Quote only / real package | Real package; never an imitation | Week 1 shows approval logic on the standard Quote only (ADR 0003) |
| CI | Paid release tool / DevOps Center / GitHub Actions | GitHub Actions; manual only for now, with a local run as the gate (ADR 0009) | We script the org lifecycle ourselves; nothing enforces the checks on a merge |

## Decision records

| ADR | Decision |
|---|---|
| [0001](adr/0001-configure-first.md) | Configure first, build only the integration core |
| [0002](adr/0002-two-layer-idempotency.md) | Two-layer idempotency |
| [0003](adr/0003-cpq-real-package-or-nothing.md) | CPQ: real package or nothing (spike passed) |
| [0004](adr/0004-stack-and-tooling.md) | Salesforce-native stack with Node tooling |
| [0005](adr/0005-code-structure-and-layering.md) | Code structure and layering |
| [0006](adr/0006-data-access-and-security.md) | Data access through selectors in user mode |
| [0007](adr/0007-integration-style.md) | Inbound REST plus platform event |
| [0008](adr/0008-testing-and-quality-gates.md) | Testing approach and quality gates |
| [0009](adr/0009-local-verification-until-public.md) | Verify locally until the repository is public |
| [0010](adr/0010-external-client-app.md) | Sign in through an External Client App |
| [0011](adr/0011-record-access.md) | Record access through sharing rules and public groups |
| [0012](adr/0012-intake-insert-and-all-or-nothing.md) | Intake inserts instead of upserting, and keeps a batch whole |
| [0013](adr/0013-subscriber-design.md) | How the subscriber applies events, fails and retries |
| [0014](adr/0014-quote-gate.md) | The quote gate is configuration |
| [0015](adr/0015-collections-cases.md) | Collections cases are Flows, an entitlement process and queue routing |
| [0016](adr/0016-synthetic-data-and-replay.md) | Synthetic data, and a replay that checks itself |
| [0017](adr/0017-settled-cases-leave-the-routing-queue.md) | A paid case leaves the routing queue |
| [0018](adr/0018-cpq-catalogue-upsert-by-external-id.md) | The CPQ catalogue is JSON in Git, upserted by external ID |
| [0019](adr/0019-cpq-calculating-user-access.md) | The user that calculates CPQ quotes may read the price rules |
| [0020](adr/0020-cpq-golden-quote-check.md) | The golden-quote check runs through the Salesforce CLI |
| [0023](adr/0023-transactional-outbox-pull.md) | Invoice requests through a transactional outbox, pulled by the AR system |
