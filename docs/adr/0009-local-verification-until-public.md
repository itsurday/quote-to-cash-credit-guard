# ADR 0009: Verify locally until the repository is public

- Status: Accepted
- Date: 2026-12-04
- Amends: [ADR 0008](0008-testing-and-quality-gates.md), only where the checks run

## Context

The repository is private and the GitHub account has no Actions quota. The scratch-org job also needs
a Dev Hub app and three repository secrets, which will not be added for now.

## Options

1. Keep the pull request triggers. Every pull request would show a failed or unstarted run.
2. Delete the workflow. The pipeline design would be lost and would have to be rebuilt.
3. Keep the workflow, start it only by hand, and run the same checks locally. Chosen.

## Decision

- `.github/workflows/ci.yml` triggers on `workflow_dispatch` only.
- `scripts/verify-local.sh` runs lint, format check, Node tests, Code Analyzer, scratch org setup and
  deploy, Apex tests and the coverage gate, and prints one table. It reuses the project org.
- The thresholds and the critical-class list are the same files CI uses.
- Restore the pull request trigger when the repository becomes public and the secrets are set.

## Consequences

- Nothing enforces the checks on a merge. They depend on someone running the script and reading it.
- A local run uses the developer's tool versions and installed packages, not a clean runner, and it
  reuses an org instead of creating a fresh one.
- The check commands are written twice, in the workflow and in the script. A change to one must be
  made in the other.

## Amendment, 2026-12-09

The repository is public. `ci.yml` also triggers on a push to `main`, which runs the static checks;
the scratch-org job is skipped on a push. The pull request trigger stays off until the Dev Hub secrets
are set, so a pull request does not show a scratch-org run that cannot pass.
