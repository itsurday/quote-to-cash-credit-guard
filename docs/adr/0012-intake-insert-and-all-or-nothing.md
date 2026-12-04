# ADR 0012: Intake inserts instead of upserting, and keeps a batch whole

- Status: Accepted. Replaces the word "upsert" in [ADR 0002](0002-two-layer-idempotency.md) and the
  spec; the idempotency design itself is unchanged.
- Date: 2026-12-04

## Context

The spec stores events with `Database.upsert(events, AR_Event__c.Event_Key__c, false)` and uses
`isCreated()` to tell a new event from a duplicate. A probe in the scratch org (rolled back) showed
what that does to a duplicate: the upsert **updated** the stored row. An event that was `APPLIED` went
back to `ACCEPTED`, and its payload was replaced by the resent one. An insert of the same key was
refused with `DUPLICATE_VALUE` and changed nothing.

## Options

1. Upsert as written. A retry rewrites history and undoes what the subscriber recorded.
2. Query for existing keys, then upsert the rest. Two parallel requests can both pass the query, and
   the second one still overwrites.
3. Upsert rows that hold only the key, then update the new ones. Needs a default status and a second
   write, and still touches the stored row.
4. Insert with partial success and read `DUPLICATE_VALUE` as "duplicate". Chosen.

## Decision

- Intake calls `Database.insert(rows, false, AccessLevel.USER_MODE)`. The unique index on
  `Event_Key__c` is still the only judge of what is new, so it is as atomic as the upsert.
- Rejected events are stored in the same insert, under `#REJECTED#` plus a SHA-256 of the payload. An
  event ID cannot contain `#`, so a rejection never uses up the real key: a corrected resend, or a
  resend after the customer was added, is processed. The same bad payload sent again keeps one row.
- A batch is kept whole. If a row fails for any reason other than a duplicate key, or a signal cannot
  be published, intake rolls back and answers HTTP 503. Otherwise a stored row without a signal would
  be answered `DUPLICATE` on every retry and never be applied.

## Consequences

- A stored event is never changed by a retry.
- One bad write fails the other 199 events too. They are safe to send again.
- Rejected rows are never deleted by the app. A sender that keeps changing a bad payload adds rows.
- `EventBus.publish` reports that a signal was queued. A delivery failure after the commit is not
  seen here; a sweep that signals old `ACCEPTED` rows again would close that gap (not built).
