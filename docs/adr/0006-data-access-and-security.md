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

## Amendment, 2026-12-04: the platform default is now user mode

The context above says that Apex runs in system mode unless the code says otherwise. At the API
version of this project (68.0) the org showed the opposite: plain DML and SOQL without a mode failed
on field-level security. The decision stands, with one change in how it is written:

- Keep `WITH USER_MODE` and `as user` explicit, so the intent is readable and does not depend on the
  class API version.
- System access must be written out (`WITH SYSTEM_MODE`, `as system`) with a reason. Test fixtures use
  it to build data the persona under test may not create.
