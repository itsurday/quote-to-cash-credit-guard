# ADR 0015: Collections cases are Flows, an entitlement process and queue routing

- Status: Accepted. Amended by [ADR 0017](0017-settled-cases-leave-the-routing-queue.md).
- Date: 2026-12-05

## Context

An invoice that goes past due needs one collections case with service-level timers, offered to an
available agent. The payment must close it. ADR 0001 says to configure this, not to code it.

What the scratch org showed while this was built:

- The default business hours of a new org run around the clock.
- Cases saved by plain DML do not go through the assignment rule (`CollectionsFlowTest` shows it).
- An assignment rule cannot be deployed in the same transaction as the new queue it names.
- A user needs field read access to `Case.EntitlementId`, even an administrator. Without it the case
  shows no service level.

## Decision

| Piece | What it does |
|---|---|
| `Collections_Case_On_Past_Due` (Flow) | Invoice becomes `Past_Due` and has no open collections case: create one, owned by the queue, with the account's entitlement |
| `Collections_Case_Close_On_Paid` (Flow) | Invoice becomes `Paid`: complete the open milestones, close the case, take it off the routing queue (ADR 0017) |
| `Collections SLA` (entitlement process) | First Contact in 240 minutes, Resolution in 2,400, in `Collections Hours` (09:00 to 17:00 Monday to Friday, America/Chicago) |
| `Collections` queue, routing configuration, service channel | Omni-Channel pushes to the most available agent |
| Case assignment rule | Sends collections cases that people or other channels create to the same queue |
| `Collections_Account_Access` group | One membership gives an agent the queue, the AR accounts and the collections cases |
| Case sharing rule | The team keeps access after an agent takes a case out of the queue |

**The Flow sets the queue as owner.** The spec's diagram runs the case through the assignment rule.
A record that a Flow creates does not go through it, and Apex written only to set that DML option
would break ADR 0001. The rule is still deployed and tested for the other ways a case can be created.

**Entitlements are made on demand.** The Flow looks for the account's entitlement on the process and
creates it when there is none. A setup step could only cover the accounts that exist when it runs.
If the process is not active, the case is still created, without a service level.

**Faults are not caught.** The Flows run inside the ledger's invoice write. A fault path that
swallowed an error would leave a past-due invoice with no case and nobody told.

## Options not taken

- An Apex trigger on `Invoice__c`: nothing here needs code.
- An asynchronous Flow path: the ledger would be safe from a case error, but the error would show only
  in Flow error mail.
- Flow test metadata: the Apex tests cover the paths, together with bulk, delivery through the event
  bus and a persona.
- Skills-based routing: the spec asks for queue routing.

## Consequences

- A fault in a collections Flow should refuse the invoice change, so its AR events end `FAILED` with
  the platform's message, and the credit status is not updated by them. This follows from the rows of
  [ADR 0013](0013-subscriber-design.md); no Flow fault was forced in the org. A row lock reported by
  a Flow is retried like any other.
- The Flows add queries and writes to each delivery, but the same number for 1 or 200 invoices. The
  ledger test counts them.
- Two invoices of one account that go past due in the same delivery, before the account has an
  entitlement, get one entitlement each. Both follow the same process.
- An agent completes First Contact by hand on the case. Nothing detects a contact.
- A case stays open when its invoice goes back to `Open`; only payment closes it.
- The platform refuses to update an SLA process once a case or entitlement has used it, deleted ones
  included. `setup.sh` therefore deploys the process only to an org that does not have it, and says
  when it skips it. Changing a used process takes entitlement versioning (not enabled) or a new org.
- `setup.sh` deploys the queue folders first. A single `sf project deploy` of `force-app` to a new org
  is expected to fail on the assignment rule.
- Deploying the assignment rule makes it the org's only active case assignment rule, and the business
  hours file also carries the org's `Default` hours. In an org with other case work, merge both first.
