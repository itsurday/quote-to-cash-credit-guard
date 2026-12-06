# Coding standards

Read `docs/ARCHITECTURE.md` and `docs/adr/` first. A new significant decision gets a new ADR.

## Commands

| Task | Command |
|---|---|
| **All checks before a merge** (GitHub CI is manual only, ADR 0009) | `bash scripts/verify-local.sh` |
| Node tests | `npm test` |
| Lint and format check | `npm run lint && npm run format:check` |
| Format | `npm run format` |
| Scratch org: create or reuse, deploy | `bash scripts/setup.sh` |
| CPQ scratch org: create or reuse, install the CPQ package, deploy | `bash scripts/setup-cpq.sh` |
| Load the CPQ catalogue (`data/cpq/`) into the CPQ org | `ORG_ALIAS=qtc-cpq bash scripts/cpq/load-catalog.sh` |
| Apex tests and coverage gate | `bash scripts/run-apex-tests.sh` |
| Live check of the integration user | `node scripts/check-integration-access.mjs` |
| Regenerate the synthetic data | `npm run generate-data` |
| Golden-quote price check against the CPQ org (`qtc-cpq`; ADR 0020) | `npm run cpq:golden` |
| Replay a fixture and compare | `npm run replay -- fixtures/demo.json` |
| Demo from a clean state, twice (deletes demo records) | `bash scripts/check-demo.sh` |
| Code Analyzer | `sf code-analyzer run --workspace . --target force-app --target scripts --target tests --target tools --config-file code-analyzer.yml --severity-threshold 2` |

## Rules

- **Configure first** (ADR 0001). Before writing Apex, check that a Flow, approval process or other
  standard feature cannot do it safely.
- **Test first.** Write the failing test, then the code.
- **One trigger per object**; it only calls its handler. No business rules in entry points.
- **All SOQL in selectors**, with bind variables and `WITH USER_MODE`. No string-built queries.
- **Access mode is written out.** At API 68 Apex runs in user mode by default; keep `WITH USER_MODE`
  and `as user` explicit, and give a reason for every `as system` (ADR 0006).
- **A new custom field** goes into the permission sets and `docs/security.md` in the same change.
- **State the sharing keyword** on every class and explain it in the class comment. Any system-mode
  access needs a written reason.
- **Bulk-safe**: no SOQL or DML in a loop.
- **No silent failures**: a rejected or failed event is stored with a reason.
- **Critical classes** go into `config/critical-classes.json` in the same change that adds them.
- Tests assert behaviour, and use `System.runAs` for persona checks. No `SeeAllData`.
- Apex: PascalCase classes, `ClassNameTest` for tests, ApexDoc on public classes and methods.
- Synthetic data only. No company names, logos or look-alike UI. No paid add-ons, real or mocked.
- Never commit keys, tokens, auth files or `.sf/`.

## AI-assisted work

Add an entry to `docs/ai-log.md` when you accept, change or reject something significant that an AI
tool produced. Say how you checked it.
