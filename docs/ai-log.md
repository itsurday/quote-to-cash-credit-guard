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

## 2026-12-03: Review of the AI-written scaffold

- **Rejected:** the CI login step deleted the JWT key as soon as the Dev Hub login succeeded. It
  looked safer, but the CLI signs in to a new scratch org with the same key. The key now stays until
  the last step, which always removes it.
- **Rejected:** `setup.sh` created a new org whenever a reachability query failed. A network fault
  would have orphaned the live org. It now stops if the alias is already taken.
- **Checked:** failing tests with a stand-in `sf` command first, then the fix. The CI key change is
  from reading how the CLI authorises scratch orgs; the first GitHub run has to confirm it.

## 2026-12-04: Local verification run

- **Asked (Claude Code):** one command that runs the CI checks on this machine.
- **Rejected:** the first version exported `ALLOW_CREATE=false` to every step. All its stand-in tests
  passed, but the first real run failed: the setting reached `npm test` and changed the `setup.sh`
  tests. The setting now goes to the setup step only, and those tests set every input themselves.
- **Checked:** a failing test for the leak, then real runs against the scratch org.
- **Also wrong:** the first test for that leak had lost the backslashes in its regular expression and
  could never pass, so its "red" step proved nothing. The corrected test was run against the leaky
  script (fails) and the fixed one (passes).

## 2026-12-04: Data model and security (Claude Code)

- **Asked:** objects, credit policy, permission sets and an integration user created by `setup.sh`.
- **Wrong assumption, caught by the org:** the earlier ADR 0006, also AI-written, said Apex runs in
  system mode by default. The first test run failed on field access for plain `insert`. ADR 0006 is
  amended.
- **Wrong tests:** the first persona tests relied on criteria sharing rules, which do not run inside a
  test transaction, and used variable names that hid an enum. The tests now share records with the
  group by hand, and a live check covers the rule on committed records.
- **Rejected:** treating the permission set as proof of least privilege. Reading the integration
  user's real field list showed it could rename and reassign accounts. A failing test, then a
  validation rule, closed that.
- **Changed:** the spec's connected app became an External Client App, after the org refused the
  connected app (ADR 0010).
- **Checked:** persona tests with `System.runAs`, and a JWT sign-in as the integration user that
  reads, writes and is refused on real records.

## 2026-12-04: Review of the access check

- **Wrong:** a generated edit lost a backslash, so the new alias check refused every normal alias.
  The unit test failed, but the command chain piped the test output and committed anyway.
- **Changed:** fixed in a follow-up commit, and checks before a commit now depend on the exit status
  of the test command itself, not of a pipe.

## 2026-12-04: REST intake (Claude Code)

- **Asked:** the inbound endpoint as the approved spec describes it, storing events with
  `Database.upsert` on the unique key and `isCreated()` to spot duplicates.
- **Rejected:** that upsert, although the spec and the earlier AI-written ADR 0002 both name it. A
  probe in the scratch org showed a duplicate **overwriting** the stored event, from `APPLIED` back to
  `ACCEPTED`. Intake inserts with partial success instead (ADR 0012), and a test holds a stored
  event unchanged across a resend.
- **Rejected:** storing a rejected event under its own `eventId`. The corrected resend would then be
  answered `DUPLICATE` and lost.
- **Added:** rollback and HTTP 503 when a write or a publish fails, because a stored row without a
  signal would never be applied.
- **Wrong:** two names that differ only by case from another (`accepted` and `ACCEPTED`, `pattern`
  and `Pattern`) did not compile, and one test passed a null assert message.
- **Checked:** tests written first against compiling stubs (24 of 26 new Apex tests failed), then run
  in the scratch org, and one event posted twice to the real endpoint as the integration user.

## 2026-12-05: Event subscriber and ledger (Claude Code)

- **Asked:** the platform event subscriber: ordered ledger, stale events, retries, credit status, and
  a running user set in metadata.
- **Wrong tests, written by the AI before the code:** one fixture changed an account's owner after
  sharing it, which removes the share; two tests expected an account write for a newly issued invoice,
  which changes no credit field. Corrected the fixtures, not the code.
- **Wrong code, caught by the compiler:** a constant `HOLD` and a parameter `hold` are the same name
  in Apex.
- **Wrong assumption, caught only on a real delivery:** all tests passed and the subscriber
  configuration deployed, but the live check showed the trigger still running as Automated Process.
  A running subscription keeps its user until it restarts; `setup.sh` now restarts it the first time.
- **Added after review:** a retry when writing the failure reason itself fails.
- **Checked:** tests written first against compiling stubs, Apex tests and the coverage gate in the
  scratch org, and a posted event applied by the integration user.

## 2026-12-05: Quote gate (Claude Code)

- **Asked:** quote formula fields, a Finance approval process and a validation rule, with no Apex
  beyond tests.
- **Wrong assumptions, refused by the org:** a Finance queue for quotes, an entry formula on a field
  that reads custom metadata, and `GrandTotal` in a formula (ADR 0014).
- **Added beyond the spec:** an "approved" flag alone would survive a later discount change, so the
  approval keeps what Finance saw. Probing bypasses added the sync rule and the rule against moving
  an opportunity onto a held account.
- **A test that passed for the wrong reason:** a probe repriced a synced quote through the
  opportunity and "was refused". It checked only for failure; the real cause was a field the rep
  could not edit. It now asserts the gate's own message.
- **Checked:** tests written first (the Apex class did not compile without the fields), then run as a
  `System.runAs` sales rep in the scratch org. The Lightning pages were not clicked through.

## 2026-12-05: Collections cases (Claude Code)

- **Asked:** collections case Flows, an entitlement process with milestones, a queue and Omni-Channel
  routing, with no Apex beyond tests.
- **Changed from the spec:** the Flow names the queue as owner, because a Flow-created case does not
  go through the assignment rule.
- **Wrong guesses, refused by the org:** the routing model value, a business hours file without the
  default entry, an entitlement process file name in lower case (it becomes the record's name), a
  widget label, and an assignment rule deployed together with its new queue.
- **Missed by the Apex tests:** they query in system mode, so nothing showed that no user could read
  `Case.EntitlementId`. The live check as a real user did; the persona test now asserts it.
- **Found in review:** a lock error inside a Flow reaches the ledger as a Flow error and would have
  been recorded as `FAILED` instead of retried. Test first, then fixed.
- **Found by running setup a second time on used data:** the platform locks an SLA process after
  first use, so the redeploy failed. `setup.sh` now skips an existing process.
- **Checked:** tests written first, Apex tests in the scratch org, the live check with the integration
  user, and one run in a headless browser: Available, case pushed, accepted, milestones visible.


## 2026-12-05: Synthetic data and replay (Claude Code)

- **Asked:** a seeded data generator, a replay CLI that compares the org with an expected file, and
  one-step seed loading.
- **Changed from the obvious design:** invoices are not seeded. Imported by an admin, they could not
  be updated by the integration user, so every invoice arrives as an event (ADR 0016).
- **Constrained on purpose:** random reordering could swap a hold event or lose a past-due balance and
  quietly change the demo's story, so only pairs of invoices that end paid are swapped.
- **Not trusted:** the expected file is computed by a model whose rules are tested by hand, never
  exported from the org it checks.
- **A test that could pass while proving nothing:** a shell edit silently dropped the backslashes of a
  regular expression, so it would have matched any output. Found by printing the edited lines. An
  earlier edit with the same cause had changed nothing at all, which a failing check count showed.
- **Checked:** tests written first against a stand-in org, then two live replays from a reset org, both
  matching 150 invoices and 40 accounts, and the demo payment closing its case and milestones.

## 2026-12-05: Documents and definition of done (Claude Code)

- **Asked:** the README, one-pager, demo script and a check of every item of the definition of done.
- **Found by the check:** the architecture, written by the AI at the start, promised an "AR Integration
  Health" list view and report. No ticket had built them. They are now configured, with tests.
- **Rejected:** writing the demo script from the spec's text alone. The spec asks for a discounted
  quote, but the seeded quotes have no lines, so a repeatable script now creates one.
- **Not claimed:** the spec's demo shows a green GitHub run and a red one for a dropped test. Neither
  exists, so the script shows the local verification and says what GitHub did run.
- **Checked:** tests for the required sections, links and demo files, written first; the report's
  counts read from the org and compared with the expected file.

## 2026-12-05: Setup on a new org (Claude Code)

- **Wrong claim, caught by the definition-of-done run:** `setup.sh` was described as one command from
  nothing, but since the quote gate it had only run against an org that already existed. On a new
  org Salesforce refused the opportunity sharing rule while it was still recalculating sharing.
- **Wrong first fix:** repeating the whole deploy. All its stand-in tests passed, but on a new org
  all ten attempts failed: each one made accounts private again, started a new recalculation and
  rolled back. The sharing rules now deploy last and on their own, and only that step is repeated.
- **Rejected:** deploying again after any failure. Only that message is retried, ten times at most;
  a real metadata error still stops at once.
- **Checked:** failing tests with a stand-in `sf` command first, then a new scratch org.

## 2026-12-05: CPQ price calculation (Claude Code)

- **Rejected:** planning around a community guide that says the calculation service must first be
  authorised in a browser. A probe on a new org showed that the Quote API calculates without it, so
  no browser automation was written.
- **Checked, not trusted:** the API names came from search text and a Salesforce Labs sample, because
  the developer guide refused automated fetching. A real org returned the prices; a 10% line discount
  changed them as expected.
- **Limit stated:** nothing is claimed about the quote line editor, price rules or bundles.

## 2026-12-05: Demo walk on a new org (Claude Code)

- **Found by the walk, missed by the tests:** a payment closed a case that was waiting in the queue,
  and Omni-Channel then pushed the closed case to an agent. The AI-written Flow and its tests looked
  at the case and its milestones, never at the routing request.
- **Rejected:** deleting the routing request, the obvious fix. A probe in the org showed that the
  platform refuses it for queue routing; an owner change withdraws it (ADR 0017).
- **Checked:** two Apex tests that failed first (one case, and a batch of 200), then the inbox again
  in a headless browser: only open cases were pushed.

## 2026-12-05: CPQ catalogue (Claude Code, one section by a local Qwen model)

- **Found beyond the tests:** all record counts and a second load were green, but one real quote
  calculation showed that the active price rule broke every headless calculation, and then that it did
  not zero the price. The counts the ticket asked for would have passed both faults.
- **Wrong first version:** the AI wrote the price rule with one action, set the special price to 0.
  CPQ computed the price again. A second action, special price type `Custom`, makes it hold.
- **Rejected:** loading the rule as inactive, and giving the platform integration user the package's
  full CPQ permission sets (refused by its licence). It got read access to the rule objects only
  (ADR 0019).
- **Checked:** calculations through the CPQ Quote API on the org while changing one field at a time.

## 2026-12-06: CPQ quote credit gate (Claude Code)

- **Accepted:** the AI copied the standard Quote gate onto `SBQQ__Quote__c` and changed the names it
  reads (`SBQQ__Account__r`, `SBQQ__NetAmount__c`, `SBQQ__CustomerDiscount__c`). The org's field list
  gave those names; they were not taken from memory.
- **Changed:** the ticket asked for a new `cpq/` folder. `cpq-app/` already existed for that purpose,
  so a second folder was not made (ADR 0021). It also asked for a `QuoteSource` seam only if Apex reads
  quotes; none does, so none was built.
- **Checked:** 12 Apex tests in the CPQ org as a `System.runAs` rep, passing on the first run, so the
  assertions were read again: the over-limit test passes only because the at-limit test stays false.
  The average-discount path is not covered; the ADR says so.

## 2026-12-06: credit panel (Claude Code)

- **Accepted:** the Apex controller, selector methods, LWC and Jest tests.
- **Changed:** the ticket wanted AR events for every user. The security model keeps `AR_Event__c`
  private, so the controller reports `eventsVisible` and the panel says why the list is empty
  (ADR 0022). The first permission set change also listed `Invoice_Number__c`; the deploy refused it
  because the field is required, so it was removed.
- **Rejected:** ESLint 10 with the LWC config (it crashed in the parser), and Prettier's default HTML
  parser for templates (it quoted the bindings).
- **Checked:** 7 Apex tests in the scratch org and 5 Jest tests; the lint and format commands.
- **Delegated:** the README section went to a worker; the run never finished, so it was written by hand.

## 2026-12-07: transactional outbox (Claude Code)

- **Accepted:** the object, trigger handler, service, REST resource and `OutboxTest` (ADR 0023).
- **Changed:** the first draft used `/ar/v1/outbox*` as the URL mapping and a method named `list`; the
  compiler refused both. A second draft failed the duplicate-in-batch check before the result check;
  the tests caught it. The close date test assumed the date stays; Salesforce sets it to today.
- **Checked:** 15 Apex tests in the scratch org, and a live GET through `sf api request rest` to prove the
  new mapping wins over `/ar/v1/*`.

## 2026-12-06: Knowledge articles (Claude Code)

- **Accepted:** the record type, three-article script, case page and permission set change (ADR 0024).
- **Changed:** an HTML field `Body__c` did not get created (deploy said "unchanged"), so a long text
  field `Steps__c` was used. Guessed names for a console Knowledge utility were all refused.
- **Checked:** SOQL on `Knowledge__kav` returned 3 online articles after `setup.sh` ran twice; a
  headless screenshot of the case page shows the Knowledge component with no suggestions.


## 2026-12-06: How-to article list (Claude Code)

- **Accepted:** selector, controller, LWC and Case page change (ADR 0024), written test first.
- **Changed:** `list` is reserved in Apex, so the method is `articles`; `WITH USER_MODE` goes before `ORDER BY`; a wired Apex mock does not work in Jest, so the component calls Apex directly.
- **Checked:** 4 Apex tests, 3 Jest tests, and a screenshot of the case page showing all 3 titles.

## 2026-12-06: Week-2 definition of done (Claude Code)

- **Accepted:** the review of the week-2 code (Apex, LWC, scripts, Node tools). Findings: none to fix.
  The credit panel and the outbox run in user mode with explicit sharing; the one `shell: true` call
  (`tools/cpq-golden/sf.mjs`) accepts only a plain org alias and fixed arguments; no key, token or
  auth file is tracked and `.secrets` and `.sf` are ignored.
- **Rejected:** reusing the existing `qtc-cpq` org to check the setup. It had been created before the
  Knowledge feature was added to its definition, so `setup-cpq.sh` failed to deploy the Knowledge
  files. A run on a deleted and recreated org passed instead; the old org was not evidence.
- **Checked:** `setup.sh`, `verify-local.sh` (all PASS) and `check-demo.sh` on the main org; a full
  `setup-cpq.sh` and `npm run cpq:golden` (5/5 PASS) on a new CPQ org.
