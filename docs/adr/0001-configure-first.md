# ADR 0001: Configure first, build only the integration core

- Status: Accepted (from the approved spec)
- Date: 2026-12-03

## Context

Salesforce already does approvals, service-level agreements, routing and simple record automation.
Code that repeats a platform feature costs coverage and maintenance, and admins cannot change it.

## Decision

Configure the approval process, validation rule, entitlement process, assignment rules, Omni-Channel
and record-triggered Flows. Write Apex only for intake idempotency, per-invoice ordering, the credit
calculation and subscriber retry.

In a production project, first evaluate the AR vendor's own connector or middleware. This repository
defines the Salesforce-side contract that any of them must meet.

## Consequences

- Less code to cover.
- The Flows need their own tests and naming rules.
