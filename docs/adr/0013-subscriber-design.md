# ADR 0013: How the subscriber applies events, fails and retries

- Status: Accepted
- Date: 2026-12-05

## Context

`AR_Signal__e` is delivered at least once, in batches. The ledger must apply events in order per
invoice, cost the same number of queries and writes for 1 or 200 events, and never lose an event
without a trace. `PlatformEventSubscriberConfig` names a running user by username, which differs in
every org.

## Decision

**Applying.** The trigger hands the event keys to `InvoiceLedgerService`, which reads only events
that are still `ACCEPTED`, locks them and their invoices, applies them in delivery order, and writes
invoices, accounts and events once each. An invoice that does not exist yet is inserted, not upserted
by number: if another transaction created it first, the unique index refuses the row and the batch is
retried.

**Checkpoints.** The work is done for the whole delivery in one transaction, so a resume checkpoint is
set for each event only after that work. The alternative, one query and write per event with a
checkpoint between them, would not stay within limits at 200 events.

**Failures.**

| What happens | Result |
|---|---|
| Event is out of date | `STALE`, with both sequence numbers |
| Unknown customer, wrong customer for the invoice, unreadable payload | That event is `FAILED` |
| One invoice row is refused | The events of that invoice are `FAILED`; the others apply |
| An account cannot be written | Its events are `FAILED`; the ledger entry stays |
| Row lock or duplicate invoice | Roll back, `EventBus.RetryableException`, at most 3 retries, then `FAILED` |
| Any other error | Roll back, the whole delivery is `FAILED` with the message |
| The failure itself cannot be written | Retry until the platform's limit, which puts the trigger in an error state |

**Running user.** `config/event-subscriber` holds the configuration with a placeholder. `setup.sh`
renders it with the integration user's username and deploys it with batch size 200. A subscription
that is already running keeps its old user, so the first time `setup.sh` also deploys the trigger as
inactive and then as written. `check-integration-access.mjs` proves the result: it posts an event
and checks that the integration user created the invoice.

## Consequences

- A redelivery reads nothing and writes nothing.
- `FAILED` is final. The same `eventId` is answered `DUPLICATE`, so the sender must send a new event
  with a higher sequence, or an admin must set the status back and publish a signal.
- An event the ledger applied can still end `FAILED` when only the account write failed. Credit is
  recalculated from the ledger by the next applied event of that account, but a hold flag carried by
  the failed event is not.
- Sequences are per invoice, while a hold belongs to the account. Holds sent on different invoices are
  not ordered against each other; the last one delivered wins.
- One unexpected error fails up to 200 events together.
- A signal for an event the integration user cannot see (an admin posted it) leaves it `ACCEPTED`.
  The same is true of events published while the subscription restarts. A scheduled sweep that signals
  old `ACCEPTED` events again would close both gaps (not built).
- Outside a scratch org, suspend and resume the subscription in Setup instead of redeploying the
  trigger.
