# ADR 0006: Data access through selectors, in user mode

- Status: Accepted
- Date: 2026-12-03

## Context

Sharing and field-level security must be shown, not claimed. Apex runs in system mode unless the code
says otherwise.

## Decision

- All SOQL lives in selector classes, uses bind variables and `WITH USER_MODE`.
- DML on behalf of a caller runs in user mode.
- Every class states its sharing keyword, and the choice is explained in a class comment.
- The platform event subscriber runs as the integration user (`PlatformEventSubscriberConfig`), not
  as Automated Process, with a least-privilege permission set.
- Any system-mode access is an exception with a written reason.

## Consequences

- A missing permission fails loudly in tests instead of leaking data.
- Permission sets must be kept complete as fields are added.
