# ADR 0014: The quote gate is configuration

- Status: Accepted
- Date: 2026-12-05

## Context

A quote for an account on Watch or Hold, or with a discount over the policy limit, needs a Finance
decision. A quote for a Hold account must not be accepted or synced without one, and the rep must not
be able to get round that. ADR 0001 says to configure this, not to code it.

What the scratch org refused while this was built:

- A queue cannot own approvals of a Quote (`QueueSobject` rejects the object).
- An approval entry formula may not use a field whose formula reads custom metadata. Field criteria
  on the same field are accepted.
- `GrandTotal` cannot be used in a formula.

## Decision

| Piece | What it does |
|---|---|
| Formula fields on Quote | Show the account's credit status and past-due amount, and say whether Finance is needed |
| `Quote.Finance_Credit_Approval` | Entry: Finance is needed and there is no current approval. Any one approver decides |
| Field updates | Write the status, and keep the amounts and credit status as submitted |
| `Finance_Approval_Current__c` | Approved, amounts unchanged, and Hold was in view if the account is on Hold now |
| Validation rule on Quote | Hold, and accepted or syncing, needs a current approval. A new record never has one |
| Two validation rules on Opportunity | Starting a sync needs a current approval; an opportunity cannot be moved onto a Hold account |

**Approvers** are the users who hold `Finance_Approver`. Their usernames differ per org, so the
process is a template in `config/approval-process` that `setup.sh` renders and deploys.

**What an approval covers** is a snapshot: subtotal, total price with tax and shipping, and credit
status. A boolean "approved" would survive a later change of the discount.

## Options not taken

- An Apex trigger for the gate: nothing here needs code (ADR 0001).
- Keep the record locked after approval: the rep could then not accept the quote.
- A lookup to one approver on the quote: it picks one person and needs a Flow to protect it.

## Consequences

- `setup.sh` must run again after `Finance_Approver` is granted or removed, and a step holds at most
  25 approvers. Checked in the org: the approvers of the active process can be changed while a
  request is waiting; that request keeps the approvers it was sent to.
- The source deploy alone is not a working gate: the approval process arrives with `setup.sh`.
- A new scratch org has two full licences, so the admin who runs `setup.sh` also plays Finance. Apex
  tests need the other licence for the sales rep.
- Any change to the amounts voids the approval, even one in the customer's disfavour.
- Only Hold blocks. Watch and large discounts are routed to Finance but not enforced, as the spec
  describes. What the gate leaves open: [security.md](../security.md#quote-gate).
