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
- The CPQ org `qtc-cpq`, if you show command 8.

## Script

| Time | Do | Say |
|---|---|---|
| 0:00–0:15 | Show the one-pager: the problem and "Build or buy" | "Finance knows who is behind. Sales does not. I configured what the platform already does and built only the safe intake and the credit calculation." |
| 0:15–0:40 | Replay the demo twice (command 1) | "372 events with repeats, reordering and two unknown customers. First run: accepted, duplicates, stale, rejected, each with a reason. Second run: all duplicates, same balances." |
| 0:40–1:15 | Run command 2. Open account AR-D001 (command 3). Show the **creditPanel**: Hold badge, past due, open invoices. Open its quote **Demo quote - 20% discount**, set the status to `Accepted` and save | "The account is on Hold with 12,500 past due, and the rep sees it on the quote page. Accepting is refused. Submit for Approval routes to Finance. A sales rep cannot edit the credit fields; tests run as that rep." |
| 1:15–1:45 | Run command 4 (payment). Refresh the AR-D001 case and the creditPanel | "A Flow opened the case with two milestones. The payment arrives: the case closes, the panel drops the invoice. No Apex in the case logic." |
| 1:45–2:15 | Close an Opportunity of an AR customer, then run `npm run ar-sim -- --once` twice (command 7). Open the account: the new invoice | "Closed won stores one outbound message in the same transaction. The AR system pulls it, issues the invoice and acks it. The second poll finds nothing. A crash between the invoice and the ack is safe: the repeat is a duplicate." |
| 2:15–2:40 | Run `npm run cpq:golden` against the CPQ org (command 8) | "A separate org runs the real CPQ package. Five fixed quotes are priced by hand and compared to the cent. Limit: I did not try the quote line editor, only the Quote API." |
| 2:40–3:00 | Show the verification table (command 6), then one rejected entry of the AI log | "The gate wants 90% coverage on each critical class. This is the full run on this machine; GitHub CI stays off while the repository is private. I rejected ESLint 10 for the LWC because its parser crashed." |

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

8. Optional, CPQ org (`bash scripts/setup-cpq.sh` first; a new org takes about 20 minutes):

   ```bash
   npm run cpq:golden
   ```

   Expected: five rows, all `PASS`. The check deletes the quotes it makes.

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
