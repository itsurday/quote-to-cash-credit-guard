# ADR 0020: The golden-quote check runs through the Salesforce CLI

- Status: Accepted
- Date: 2026-12-05

## Context

ADR 0003 found that the CPQ Quote API calculates a quote headless (outcome a). A change to the CPQ
configuration (a tier, a price rule, a list price) can change prices without any test failing. We
want one command that builds fixed quotes, lets CPQ price them and compares the result with prices
worked out by hand.

The replay tool (`tools/replay`) logs in as the integration user with a JWT. That user and its
connected app exist only in the main org. The CPQ org (`qtc-cpq`) is separate and has no such app.

## Decision

1. **Expected prices live in `fixtures/cpq/golden-quotes.json`**, each with its arithmetic, worked out
   from `data/cpq/` and not copied from a CPQ answer. The fixture is the oracle.
2. **`tools/cpq-golden` calls the org through the Salesforce CLI** (`sf api request rest`, `sf data
   query`), as `scripts/cpq/` does. The CLI holds the login, so the tool handles no token or key.
   This replaces the "same auth helper as `tools/replay`" idea of the ticket: that helper needs a
   connected app that the CPQ org does not have, and a second one would only add secrets to keep.
3. **One composite REST call creates a quote**: account, quote and lines, all or nothing. The first
   line is the bundle and the other lines are its options (`SBQQ__RequiredBy__c`,
   `SBQQ__ProductOption__c`). Then `QuoteReader` and `QuoteCalculator` give the priced model. The
   check never saves the calculated model, so the stored quote stays as created.
4. **Compare to the cent**, per line (`SBQQ__NetTotal__c`) and for the quote (`SBQQ__NetAmount__c`).
   A missing or unexpected line is a difference too.
5. **Every quote is deleted in a `finally` block**, with its account, also when the calculation
   fails. A failed run leaves no quote behind.
6. **Logic and I/O are separate.** `compare.mjs`, `golden.mjs` (request building, reading, the run)
   and `report.mjs` are pure and tested with a stand-in org. Only `sf.mjs` starts a process.

## Options not taken

| Option | Why not |
|---|---|
| JWT login as in `tools/replay` | Needs a connected app and key in the CPQ org: more secrets, no gain |
| Create quotes with anonymous Apex | One `sf apex run` per quote, and the ids come back through log text |
| Take the expected prices from the first CPQ answer | Then the check only proves CPQ equals itself |
| Add the check to `verify-local.sh` | The main org has no CPQ; the check needs `qtc-cpq` |

## Consequences

- The check needs `sf` on the PATH and an authorised `qtc-cpq` org with the catalogue loaded.
- Exit codes: 0 all quotes pass, 1 at least one mismatch, 2 the check could not run.
- Prices of quotes with more than one bundle or with subscription terms other than 12 months are not
  covered.
