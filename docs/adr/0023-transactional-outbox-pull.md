# ADR 0023: Invoice requests through a transactional outbox, pulled by the AR system

- Status: Accepted
- Date: 2026-12-07

## Context

When a deal is Closed Won, the AR system must get an invoice request. It must never be lost and never
sent twice, even when the send fails. A callout from the Opportunity save would fail the save or lose
the request (a callout cannot be rolled back with the data). The scratch org cannot reach a server on
this PC, so Salesforce cannot push.

## Decision

- **Transactional outbox.** An Opportunity trigger inserts one `Outbound_Message__c` in the same
  transaction as the stage change. If the save rolls back, the message goes too; if it commits, the
  message exists.
- **Apex, not a Flow** (an exception to [ADR 0001](0001-configure-first.md)): a Flow cannot upsert on an
  external ID, and building the JSON with a line summary in a Flow is hard to read and to test.
  `OpportunityTrigger` only calls `OpportunityTriggerHandler`.
- **Idempotent key.** `Message_Key__c` (unique external ID) = Opportunity Id + `INVOICE_REQUEST`. The
  handler skips keys that exist and upserts the rest on the key, so a re-save, or a re-open and
  re-close, never makes a second message and never sets a SENT message back to PENDING.
- **Pull, not push.** `GET /ar/v1/outbox?limit=50` returns messages that are PENDING or FAILED and due
  (`Next_Attempt_At__c <= now`). `POST /ar/v1/outbox/ack` takes a list of `{messageKey, result, error}`.
  Each item gets its own result; an unknown key is a per-item error, not an exception.
- **Backoff.** A FAILED ack adds 1 to `Attempts__c` and sets the next attempt 1, 2, 4, 8 minutes
  later (2^(attempts-1)). The fifth failure sets DEAD, with no next attempt. SENT and DEAD are final:
  a later FAILED cannot undo SENT.
- **Delivery is at-least-once.** The AR side must treat `messageKey` as its idempotency key. We never
  hand out a SENT message again.
- **Access.** Only `AR_Integration` grants `OutboxResource` and the object. The object is Public
  Read/Write by default because reps own the Opportunities that create it and the integration user
  must see every row; object permission, not record sharing, is what keeps others out. The trigger
  writes in system mode (reps do not hold the permission set).

## Consequences

- The Opportunity save does not depend on the AR system being up.
- A DEAD message needs a person: admins can read and reset it.
- Message latency is the polling interval of the AR side.
- A deal on an account with no `AR_Customer_Id__c` still creates a message (customerId null): the
  request is never lost, and the AR side rejects it with a reason.
