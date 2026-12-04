# ADR 0007: Inbound REST plus platform event

- Status: Accepted
- Date: 2026-12-03

## Context

The sender needs a fast answer for each event. Processing needs row locks and may need to retry.

## Options

1. Process inside the REST call. Simple, but lock errors and limits become the sender's problem.
2. Store and publish a platform event. Chosen.
3. Bulk API upsert by the sender. No per-event rules or reasons at intake.

## Decision

A versioned Apex REST endpoint (`/ar/v1/events`) validates and stores events, then publishes a high-volume
platform event after commit. A subscriber applies them. The response reports each event as
`ACCEPTED`, `DUPLICATE` or `REJECTED` with a reason.

## Consequences

- The sender and the processing fail and retry independently.
- Account and invoice data is eventually consistent, normally within seconds.
- Developer Edition has low platform event delivery limits, so demo volumes stay small.
