# ADR 0021: The credit gate on a CPQ quote is the same configuration, on `SBQQ__Quote__c`

- Status: Accepted
- Date: 2026-12-06

## Context

In the CPQ org a customer on credit Hold needs Finance approval for a CPQ quote, as it does for a
standard Quote in the main org ([ADR 0014](0014-quote-gate.md)). The main org must still deploy
without the CPQ package ([ADR 0003](0003-cpq-real-package-or-nothing.md)), and no paid add-on may be
used. Advanced Approvals (a separate, licensed package) is not installed.

## Decision

The gate is configuration, not Apex ([ADR 0001](0001-configure-first.md)). It sits in `cpq-app/`,
which only `scripts/setup-cpq.sh` deploys, so nothing in `force-app/` names an `SBQQ__` object (a Node
test checks this).

| ADR 0014 on `Quote` | On `SBQQ__Quote__c` |
|---|---|
| `Account_Credit_Status__c`, `Account_Past_Due_Amount__c` (through `Opportunity.Account`) | Same names, through `SBQQ__Account__r` |
| `Needs_Finance_Approval__c`: discount over the limit, Watch or Hold | Same. The discount is `SBQQ__CustomerDiscount__c` (the rep's additional discount) or `SBQQ__AverageCustomerDiscount__c` (what the lines add up to) |
| `Finance_Reviewed_Subtotal__c` and `_Total__c` | One `Finance_Reviewed_Net_Amount__c`, kept from `SBQQ__NetAmount__c`: the net amount already holds the line discounts, taxes are not on a CPQ quote |
| `Finance_Approval_Current__c`, `Finance_Approval_Status__c`, `Finance_Reviewed_Credit_Status__c` | Same |
| Approval process `Quote.Finance_Credit_Approval` | `SBQQ__Quote__c.Finance_Credit_Approval`: same entry criteria, one step, the users who hold `Finance_Approver`, first answer decides |
| Validation rule: Hold, and accepted or syncing, needs a current approval | Same message, on `SBQQ__Status__c = Accepted` |

The approval process is a template in `config/approval-process-cpq`. `scripts/cpq/configure-quote-gate.sh`
renders it with `scripts/approval-process.mjs` (given the template folder as a third argument) and
deploys it, as `setup.sh` does for the standard Quote. `setup-cpq.sh` runs it last.

**No `QuoteSource` seam.** The ticket asked for an interface only if some Apex reads quotes for the
gate. None does: the gate is formula fields, an approval process and a validation rule. The only Apex
is the tests. An interface with two implementations and `Type.forName` would be code with no caller.
If a later feature needs Apex to read quotes (a Flow can use either object directly), add the seam
then, with the standard-Quote implementation in `force-app/` and the CPQ one in `cpq-app/`.

**The existing `cpq-app/` directory is used** instead of a new `cpq/`. It was made earlier for the
catalogue keys; it is already the CPQ-only package directory, deployed only by the CPQ scripts.

**Access.** `CPQ_Quote_Credit_Read` gives read on the seven gate fields and no edit. Nobody holds
edit, so nobody can forge a decision; the approval process writes it. See
[security.md](../security.md#cpq-quote-gate).

## Options not taken

| Option | Why not |
|---|---|
| Advanced Approvals (`sbaa__`) | A separate licensed package, not installed, and the ticket forbids it. A standard approval process does the one thing needed here: a single Finance step |
| Apex trigger on `SBQQ__Quote__c` | A managed object with its own triggers, and nothing here needs code |
| Reuse the standard Quote's formulas | They read `Opportunity.Account`; a CPQ quote has its own account lookup, and the CPQ quote's amounts are not Quote's |

## Consequences

- Two copies of the same rules (standard and CPQ) must be kept in step by hand. A change to the
  policy needs both; `Credit_Policy__mdt` is shared, so the limit is one value.
- Only status Accepted is blocked. A Hold quote can still be marked primary, which syncs it to the
  opportunity, and CPQ's own approval statuses are not used. This is narrower than the standard Quote
  gate, which also blocks syncing. Accepted by the ticket; closing it needs a rule on
  `SBQQ__Primary__c` and an opportunity rule.
- The test proves the discount path through `SBQQ__CustomerDiscount__c`. The average-discount path
  (a discount on the lines) needs a CPQ calculation and is not tested.
- The Apex test runs only in the CPQ org: `sf apex run test --target-org qtc-cpq --class-names CpqQuoteGateTest`.
  The main-org coverage gate does not see it, and it is not a critical class (it is a test).
- A test user needs one CPQ licence. A scratch org has four, and the integration user holds one.
