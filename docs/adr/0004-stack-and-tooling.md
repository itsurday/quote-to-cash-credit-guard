# ADR 0004: Salesforce-native stack with Node tooling

- Status: Accepted
- Date: 2026-12-03

## Context

The role is a Senior Salesforce Developer role. An earlier portfolio project already shows Java and
Spring integration. The project must run on free editions.

## Decision

- Business logic runs on the platform: Apex, Flows, platform events, standard Sales and Service Cloud.
- Salesforce DX source format; one package directory, `force-app`.
- Off-platform code is small Node scripts (replay CLI, data generator, coverage gate), as ES modules.
- API version 68.0, the Dev Hub's current version.
- No paid add-ons. They are not used and not mocked.

## Consequences

- One language off the platform, with no build step.
- Week 1 has no Lightning Web Component. LWC and its Jest tooling arrive with the first week-2 item.
