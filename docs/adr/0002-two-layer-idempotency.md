# ADR 0002: Two-layer idempotency (unique key at intake, sequence guard at the ledger)

- Status: Accepted (from the approved spec)
- Date: 2026-12-03

## Context

Senders retry. Platform events are delivered at least once and can be delivered again after a
subscriber error.

## Decision

- Intake writes each event under the unique `AR_Event__c.Event_Key__c` and publishes a signal only for
  newly created rows. It inserts rather than upserts ([ADR 0012](0012-intake-insert-and-all-or-nothing.md)).
- The subscriber applies an event only if its `sequence` is greater than the invoice's
  `Last_Sequence__c`, and it locks the invoice rows with `FOR UPDATE`.
- Events carry absolute balances, not deltas, so skipping a stale event loses no money.

## Consequences

- Correct under duplicates and reordering.
- The sender must give a per-invoice sequence and absolute balances. The API contract states this.
- Lock contention on busy invoices is handled by `EventBus.RetryableException` with a retry limit.
