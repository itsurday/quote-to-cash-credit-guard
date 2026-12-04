# AI log

Where AI tools were used, what they produced, what was rejected or changed, and how it was checked.

## 2026-12-03: Coverage gate

- **Asked (Claude Code):** a script that fails CI when a critical class is under 90% coverage.
- **Rejected:** using the report's `coveredPercent`. It is rounded, so 224 of 250 lines (89.6%) can
  show as 90. The gate computes from line counts.
- **Rejected:** skipping a listed class that is missing from the report. A rename would then switch
  the gate off without notice. Missing means fail.
- **Checked:** tests written first against a report shape captured from a real scratch org run, then
  the script run on the real report of a half-covered probe class (it failed, as it should).

## 2026-12-03: CPQ install spike

- **Asked:** whether the real CPQ package installs from this Dev Hub.
- **Changed:** the package ID in the community guide was old. The current one was read from the
  official install page, which only shows links after a browser runs its scripts.
- **Not claimed:** the install passed, but price calculation was not tested (ADR 0003).
- **Checked:** package list, licence assignment and a test CPQ quote record in the org.

## 2026-12-03: Code Analyzer configuration

- **Produced:** a first scan that passed but listed 19 findings from Lightning Web Component rules
  applied to plain Node scripts.
- **Changed:** those rules are switched off until a component exists, instead of adding suppressions
  to the scripts.
- **Checked:** a deliberate SOQL injection still fails the scan (`pmd:ApexSOQLInjection`, severity 2).
