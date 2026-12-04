# ADR 0005: Code structure and layering

- Status: Accepted
- Date: 2026-12-03

## Context

The code will be read closely. Triggers with inline logic and queries spread through services are
hard to test and to review.

## Decision

- One trigger per object. The trigger only calls a handler.
- Entry points (REST resource, handlers) translate input. Services hold rules. Selectors hold SOQL.
- Folders under `classes/`: `selectors/`, `triggerhandlers/`, `tests/`; services stay at the top.
- No generic trigger framework or interface until a second implementation needs it. The one planned
  seam is `QuoteSource` (ADR 0003).

## Consequences

- Rules can be tested without HTTP and without the event bus.
- A few more files than a script-style design.
