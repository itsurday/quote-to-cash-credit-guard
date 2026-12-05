# ADR 0016: Synthetic data, and a replay that checks itself

- Status: Accepted
- Date: 2026-12-05

## Context

The demo needs customers, about 150 invoices, quotes and an event stream with repeats, reordering and
unknown customers. A replay must show that sending it twice leaves the same balances. Only the
integration user may own invoices, because their sharing default is read-only (ADR 0011).

## Decision

- `scripts/generate-data.mjs` writes everything from `@faker-js/faker` (pinned) with seed 536. The
  files are committed, and a test fails when they differ from what the generator writes.
- **The seed holds no invoices.** `data/` has customers, opportunities and quotes, loaded by
  `setup.sh` with `sf data import tree`. Invoices exist only because AR events arrived, as in real use.
- **The expected result is computed outside the org**, by a small JavaScript model of the intake and
  ledger rules (`scripts/demo-data/expected.mjs`). Its tests state each rule by hand.
- **Only safe pairs are reordered.** The swapped events belong to invoices that end paid, and none is a
  hold event, so the demo's credit stories do not depend on which events were drawn.
- `tools/replay` signs in as the integration user, posts batches of 200 in order, waits until no
  stored event is `ACCEPTED`, then reads invoices and accounts and compares. It exits with 1 on any
  difference, including a stale or rejected event that was not expected.
- `scripts/apex/reset-demo.apex` removes the replayed records. `scripts/check-demo.sh` resets,
  replays twice, and runs in local verification and in the CI scratch-org job.

## Options not taken

- Seeding invoices with the data import: they would belong to the admin, and the subscriber could not
  update them. Their sequence numbers would also have to agree with the stream.
- Writing the expected file by exporting the org after a run: it would only prove the org agrees with
  itself.
- A JWT library: Node signs the assertion itself in a few lines (`tools/replay/auth.mjs`).

## Consequences

- The ledger rules are written twice, in Apex and in the model. A change to one needs the other; the
  replay fails if they disagree.
- The replay reports differences against a ledger that started empty. Records changed by hand, or the
  demo payment, make `demo.expected.json` fail until the demo is reset.
- Event IDs are fixed, so a regenerated stream needs a reset before it is replayed into a used org.
- An org holds one copy of the seed; `setup.sh` does not update seed records that exist.
