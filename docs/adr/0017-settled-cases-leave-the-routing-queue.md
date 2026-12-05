# ADR 0017: A paid case leaves the routing queue

- Status: Accepted. Amends [ADR 0015](0015-collections-cases.md).
- Date: 2026-12-05

## Context

The demo walk on a new org found settled cases in an agent's Omni-Channel inbox. A payment closed a
case that was still waiting in the `Collections` queue, but closing it did not withdraw its routing
request (`PendingServiceRouting`). Omni-Channel then pushed a closed case to an agent. The Apex
tests of ADR 0015 passed, because none of them looked at the routing request after a payment.

What the scratch org showed:

- Changing the owner away from the routed queue removes the routing request.
- A routing request of a queue cannot be deleted
  (`You can’t delete queue-based Pending Service Routing records`).

## Decision

`Collections_Case_Close_On_Paid` closes the case and then moves it, if the `Collections` queue still
owns it, to a second queue, `Collections Settled`. That queue has the same members and no routing
configuration. A case that a person owns keeps its owner.

## Options not taken

- Deleting the routing request: the platform refuses it.
- Giving the case to a user, for example the integration user: it would credit work to somebody who
  did none, and that user would need access to cases.
- Skills-based routing, where a request can be deleted: it needs Apex or more Flow to route every
  case, for the same visible result.

## Consequences

- A settled case that nobody took shows `Collections Settled` as its owner. The team still sees it,
  through the queue and the `Collections_Cases` sharing rule.
- One more owner change, and two more lookups, in the delivery that pays an invoice. The number does
  not grow with the number of invoices; the full-batch test covers 200.
- A person who closes a queued case by hand, without taking it first, leaves its routing request in
  place. Only the payment Flow moves the case.
- `CollectionsFlowTest` asserts that no routing request is left, for one case and for a full batch.
