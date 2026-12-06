# Demo script (3 minutes)

All data is synthetic. The org alias is `quote-to-cash-credit-guard`.

## Before you start

Run these once, a few minutes before. They are not part of the three minutes.

```bash
bash scripts/setup.sh
bash scripts/verify-local.sh   # takes several minutes; keeps its logs in test-results/verify/
sf apex run --file scripts/apex/reset-demo.apex --target-org quote-to-cash-credit-guard
```

Open these in advance:

- A terminal in the repository.
- [one-pager.md](one-pager.md), [ai-log.md](ai-log.md), [ADR 0003](adr/0003-cpq-real-package-or-nothing.md).
- The org, in the Collections Console app, with the Omni-Channel widget closed:
  `sf org open --target-org quote-to-cash-credit-guard`
- The result of the local verification run (command 6), ready in a second terminal.

## Script

| Time | Do | Say |
|---|---|---|
| 0:00–0:20 | Show the one-pager: the problem and "Build or buy" | "Finance knows who is behind. Sales does not. I configured what the platform already does and built only the safe intake and the credit calculation." |
| 0:20–1:00 | Replay the demo twice (commands 1) | "372 events with repeats, reordering and two unknown customers. First run: accepted, duplicates, stale and rejected, each with a reason. Second run: all duplicates, and the same balances. The command compares the org with an expected file." |
| 1:00–1:30 | Run command 2. Open account AR-D001 (command 3), then its quote **Demo quote - 20% discount**. Set the status to `Accepted` and save. Then Submit for Approval | "The account is on Hold with 12,500 past due. Accepting is refused. Submitting routes to Finance. A sales rep cannot edit the credit fields; tests run as that rep." |
| 1:30–2:15 | Open the account's collections case: milestones. In the Omni-Channel widget choose `Collections Available`, accept the pushed case. Run command 4 and refresh the AR-D001 case | "A Flow opened the case with a first-contact and a resolution target. Omni-Channel pushes queued work to the agent. The payment arrives: the case closes and the milestones complete. No Apex here." |
| 2:15–2:40 | Show the AR Integration Health report (command 5), then the verification table and the coverage table of the local run (command 6) | "Nothing fails silently. The gate wants 90% coverage on each critical class. This is the full pipeline run on this machine; GitHub CI stays off until the repository is public. In a pull request on 2026-12-04, GitHub failed a deliberate SOQL injection." |
| 2:40–3:00 | Show two entries of the AI log and the CPQ spike result | "I rejected the specified upsert because a duplicate overwrote the stored event. The real CPQ package installs; I have not configured it, and I did not imitate it." |

## Commands

1. Replay twice:

   ```bash
   npm run replay -- fixtures/demo.json
   npm run replay -- fixtures/demo.json
   ```

2. Create the discounted quote for the customer on hold:

   ```bash
   sf apex run --file scripts/apex/demo-quote.apex --target-org quote-to-cash-credit-guard
   ```

3. Find the account, then search its name in the org:

   ```bash
   npm run replay -- --find AR-D001
   ```

4. Pay the past-due invoice:

   ```bash
   npm run replay -- fixtures/demo-payment.json
   ```

5. Open the reports, folder **AR Integration**:

   ```bash
   sf org open --target-org quote-to-cash-credit-guard --path lightning/o/Report/home
   ```

   The list views **Needs Attention** and **Stale** are on the **AR Events** tab.

6. Show the result of the local verification run and its coverage table:

   ```bash
   cat test-results/verify/summary.md
   grep -A 12 "| Class | Coverage | Result |" test-results/verify/apex.log
   ```

7. Optional, close the loop: play the AR system for a closed deal. Close an Opportunity of an AR
   customer that has an Amount, then:

   ```bash
   npm run ar-sim -- --once
   npm run ar-sim -- --once
   ```

   The first run polls the outbox, issues one invoice and acks it `SENT`; the second polls nothing.
   Open the account: the new invoice (`INV-` and ten characters) is in the Invoices list and in the
   creditPanel. If the run dies between the event and the ack, the next run gets `DUPLICATE` from
   the intake and only acks (covered by `tests/tools/ar-sim.test.mjs`). `--fail-rate 0.3` acks some
   messages `FAILED` to show the backoff; `--loop --interval 30` keeps polling.

## What to expect

| Step | Result |
|---|---|
| First replay | 336 `ACCEPTED`, 34 `DUPLICATE`, 2 `REJECTED`; 17 stored events end `STALE`; matches `fixtures/demo.expected.json` |
| Second replay | 0 `ACCEPTED`, 370 `DUPLICATE`, 2 `REJECTED`; the same balances |
| Health report | `APPLIED` 319, `STALE` 17, `REJECTED` 2 (the second run adds no rows: the same bad payload lands on the same row) |
| Payment | The case of invoice INV-D0001 closes and both milestones show a completion date. If nobody had taken it, its owner becomes `Collections Settled` |

## Notes

- A reset deletes the demo cases. Close case tabs left open in the console, or they show that the
  record cannot be found.
- Omni-Channel pushes the oldest waiting case, which need not be the AR-D001 one. Show AR-D001's case
  from the account.
- After command 4, `demo.json` no longer matches. Reset before the next demo.
- One person plays sales rep, Finance and collections agent in a new scratch org. The separation of
  these roles is proven by the `runAs` tests, not by this walk-through
  ([security.md](security.md)).
- The GitHub runs are from 2026-12-04 and cover the static checks only
  ([ADR 0009](adr/0009-local-verification-until-public.md)). A red run for a dropped test has not been
  shown on GitHub.
