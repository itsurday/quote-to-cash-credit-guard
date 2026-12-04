# ADR 0010: The integration signs in through an External Client App

- Status: Accepted
- Date: 2026-12-04

## Context

The spec asks for a connected app with the OAuth 2.0 JWT bearer flow, pre-authorised through a
permission set. A deploy of a connected app to a new scratch org fails: "You can't create a connected
app. To enable connected app creation, contact Salesforce Customer Support."

## Options

1. Ask Salesforce Support to enable connected apps. A manual step for every Dev Hub, against the
   one-command setup.
2. Create the app by hand in Setup. Also manual, and not in source control.
3. Deploy an External Client App, the successor of the connected app. Chosen.

## Decision

- `config/external-client-app/` holds the app, its OAuth settings and its policy: JWT bearer with a
  certificate, `AdminApprovedPreAuthorized`, permission set `AR_Integration`.
- It stays outside `force-app`, because the certificate differs on every machine. The committed
  template holds a placeholder.
- `setup.sh` creates a key pair in `.secrets/`, fills the certificate in, deploys the app, reads back
  the consumer key the org generated, and records the connection details beside the key.
- The integration user holds the Salesforce Integration licence and is created by anonymous Apex that
  is safe to run again.

## Consequences

- No manual step and nothing secret in Git.
- A Developer Edition scratch org has one Salesforce Integration licence, so there is exactly one
  integration user.
- A new app can take a few minutes to accept logins; `check-integration-access.mjs` waits for it.
- The certificate expires after a year.
