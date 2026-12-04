# ADR 0003: CPQ: real package or nothing

- Status: Accepted (from the approved spec). Spike pending.
- Date: 2026-12-03

## Context

CPQ is the target role's largest required skill. CPQ is a licensed managed package. A community
repository shows that it can be installed in a scratch org, but this Dev Hub's licence is unverified.

## Decision

On day 1, try the install for at most half a day: scratch-org CPQ feature, `sf package install`, CPQ
permission set licence.

- Pass: week 2 adds one bundle, one price rule and one discount schedule (records kept in Git and
  loaded with a data plan) and a golden-quote check. The credit guard reads quotes through a
  `QuoteSource` interface.
- Fail: no imitation pricing engine. The README states the gap and why.

## Consequences

The CPQ evidence is real or absent, never faked.
