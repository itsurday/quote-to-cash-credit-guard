# ADR 0008: Testing approach and quality gates

- Status: Accepted. Where the checks run is amended by [ADR 0009](0009-local-verification-until-public.md).
- Date: 2026-12-03

## Context

The role asks for 90% or more coverage on critical code. An org-wide average hides weak classes, and a
scratch org per push would use up the shared daily limit.

## Decision

- Test first. Apex tests assert behaviour (duplicates, out-of-order, unknown customer, personas with
  `System.runAs`), not only coverage.
- Node scripts are tested with the built-in `node --test` runner. No test framework dependency.
- Every pull request: ESLint, Prettier, Node tests, Salesforce Code Analyzer (fail on severity 1 or 2).
- Pull requests to `main` also: a fresh scratch org, deploy, Apex tests, and a coverage gate for the
  classes listed in `config/critical-classes.json`. The org is deleted afterwards.
- The gate fails if a listed class is missing from the coverage report. A ticket that adds a critical
  class also adds it to the list.

## Consequences

- Fast feedback without org cost on most pushes.
- The list is maintained by hand, so review must check it.
