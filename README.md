# Quote-to-Cash Credit Guard

[![CI](https://github.com/itsurday/quote-to-cash-credit-guard/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/itsurday/quote-to-cash-credit-guard/actions/workflows/ci.yml)

> Personal portfolio project; not affiliated with any company; the domain is generic. All data is
> synthetic.

A Salesforce app that takes in events from an accounts-receivable (AR) platform safely: no duplicate
effects, no damage from out-of-order messages. It puts each customer's credit status in front of
sales before a quote goes out, and opens collections cases with service-level milestones.

## Problem

A company sells advertising and software to business customers. Sales lives in the CRM; invoices,
payments and credit limits live in a finance platform. Without a connection, a rep can quote a
customer that is 60 days past due. With a naive connection, a retried message counts a payment twice
and a late message moves a paid invoice back to past due.

## Solution

An idempotent Apex REST endpoint stores AR events and publishes a platform event. A subscriber
applies them in order per invoice and recalculates credit status. Approvals, SLAs, routing and case
creation are standard Salesforce configuration. See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Skills map

How the project maps to the job requirements.

| Requirement | Where | State |
|---|---|---|
| Apex: bulk-safe, async | [Intake service](force-app/main/default/classes/ArEventIntakeService.cls): 200 events cost one query, one insert, one publish. [Ledger service](force-app/main/default/classes/InvoiceLedgerService.cls): row locks, five queries and three writes per delivery, checkpoints and capped retries | Built |
| SOQL/SOSL | [Selector classes](force-app/main/default/classes/selectors/) in user mode, aggregate past-due totals; [SOSL customer lookup](tools/replay/salesforce.mjs) with escaped input | Built |
| Flows | Record-triggered [create](force-app/main/default/flows/Collections_Case_On_Past_Due.flow-meta.xml) and [close](force-app/main/default/flows/Collections_Case_Close_On_Paid.flow-meta.xml) of collections cases, [tested from Apex](force-app/main/default/classes/tests/CollectionsFlowTest.cls) | Built |
| Security and sharing model | [Who can see what](docs/security.md): private sharing, permission sets, sharing rules, `runAs` tests, live access check | Built |
| Sales Cloud | [Quote gate](docs/adr/0014-quote-gate.md): cross-object formulas, [approval process](config/approval-process), validation rules, layouts; [tests as a sales rep](force-app/main/default/classes/tests/QuoteGateTest.cls) | Built |
| Service Cloud | [Case lifecycle](docs/adr/0015-collections-cases.md): record type, entitlement process with two business-hours milestones, queue, assignment rule, Omni-Channel queue routing, console app | Built |
| REST and event-driven integration | [REST contract](docs/api/ar-events.schema.json), idempotent Apex REST, platform event publish and subscriber, [replay CLI](tools/replay/) with JWT sign-in | Built |
| Salesforce DX, Git, CI/CD | `scripts/`, [CI workflow](.github/workflows/ci.yml), coverage gate | Built; static checks run on GitHub on every push to `main`, the scratch-org job runs locally (Dev Hub secrets not set on GitHub) |
| CPQ | [ADR 0003](docs/adr/0003-cpq-real-package-or-nothing.md), [ADR 0018](docs/adr/0018-cpq-catalogue-upsert-by-external-id.md), [ADR 0020](docs/adr/0020-cpq-golden-quote-check.md) | Built on the real package (outcome (a) of ADR 0003): headless price calculation through the Quote API, one bundle, one discount schedule and one price rule as data, Finance credit gate on a CPQ quote ([ADR 0021](docs/adr/0021-cpq-quote-credit-gate.md)), golden-quote check 5/5 PASS ([ADR 0020](docs/adr/0020-cpq-golden-quote-check.md)). Limit: the quote line editor (browser UI) was not tried; prices are calculated through the API |
| AI-assisted development with judgment | [AI log](docs/ai-log.md), [PR template](.github/pull_request_template.md), [CLAUDE.md](CLAUDE.md) | Built |
| Explaining trade-offs to non-technical leaders | [One-pager](docs/one-pager.md), [demo script](docs/demo.md) | Built |
| LWC | [creditPanel](force-app/main/default/lwc/creditPanel) and [collectionsHowToArticles](force-app/main/default/lwc/collectionsHowToArticles): status badge, past due, open invoices and events in user mode; Jest tests and LWC lint ([ADR 0022](docs/adr/0022-credit-panel.md)) | Built |
| Outbound integration (outbox) | Closed-won stores a message in the same transaction; the AR system pulls and acks over Apex REST with retries and a dead state; [simulator](tools/replay/ar-sim.mjs) `npm run ar-sim` ([ADR 0023](docs/adr/0023-transactional-outbox-pull.md)) | Built |
| Knowledge | Collections how-to articles on the case page ([ADR 0024](docs/adr/0024-knowledge-articles.md)) | Built |

## Status

The week-1 MVP and the week-2 items (CPQ org, credit panel, outbox, Knowledge articles) are built
and checked locally with `bash scripts/verify-local.sh`. CPQ status: outcome (a) of ADR 0003, the real
package prices quotes headlessly. Not done: a scratch-org run on GitHub, which needs the Dev Hub secrets
([ADR 0009](docs/adr/0009-local-verification-until-public.md)).

## How to run

Needs: Salesforce CLI, Node 22 or later, Bash (Git Bash on Windows), OpenSSL (part of Git Bash), and
a Dev Hub authorised as `dev-hub`.

```bash
npm ci
bash scripts/setup.sh      # creates or reuses one scratch org, deploys, assigns permissions, loads data
npm run replay -- fixtures/demo.json   # sends the demo events, see "Replay the demo"
sf org open --target-org quote-to-cash-credit-guard
```

The script deploys the source (the queue first; an SLA process that is already there is left as it
is; the sharing rules last and on their own, waiting while a new org recalculates sharing), gives you the `AR_Admin`, `Finance_Approver` and
`Collections_Agent` permission sets, puts you in the collections team, creates the API-only
integration user, deploys the quote approval process with the holders of
`Finance_Approver` as approvers, makes the event subscriber run as the integration user, and deploys
the OAuth app that user signs in with. The key pair is generated into
`.secrets/` (never committed). It then loads the synthetic seed once: 40 customers, with opportunities
and quotes for 15. It is safe to run again.

The org is built from source. If it was last deployed from another copy of the repository, or changed
in Setup, the deploy stops with a conflict. Retrieve the changes you want to keep, or overwrite them
with `sf project deploy start --source-dir force-app --ignore-conflicts`, then run the script again.

## Replay the demo

```bash
npm run replay -- fixtures/demo.json          # 372 events: repeats, reordering, unknown customers
npm run replay -- fixtures/demo.json          # again: all duplicates, the same balances
npm run replay -- fixtures/demo-payment.json  # pays one past-due invoice: its case closes
npm run replay -- --find AR-D001              # SOSL lookup by customer ID or name
```

The command signs in as the integration user, posts batches of 200, waits for the subscriber, prints
the counts with every stale, failed and rejected event, and compares invoices and accounts with the
fixture's `.expected.json`. It exits with 1 on any difference. A first run into a clean org answers
336 `ACCEPTED`, 34 `DUPLICATE` and 2 `REJECTED`, and 17 events end `STALE`.

After the payment, `demo.json` no longer matches. To start again (this deletes the replayed invoices,
cases and events, all synthetic):

```bash
sf apex run --file scripts/apex/reset-demo.apex --target-org quote-to-cash-credit-guard
```

The data comes from `npm run generate-data` (fixed seed, same files every time; nothing is real).

## Demo

The three-minute walk-through, with commands and expected results: [docs/demo.md](docs/demo.md).
For a non-technical reader: [docs/one-pager.md](docs/one-pager.md).

What needs a person is in the report **AR Integration Health** (folder **AR Integration**) and in the
list views **Needs Attention** and **Stale** of the **AR Events** tab.

## Send events

`POST /services/apexrest/ar/v1/events`, signed in as the integration user, with 1 to 200 events:

```json
{
  "events": [
    {
      "eventId": "evt-0001",
      "type": "INVOICE_ISSUED",
      "customerId": "C-100",
      "invoiceNumber": "INV-1001",
      "sequence": 1,
      "openBalance": 1200.5,
      "amount": 1200.5,
      "dueDate": "2026-12-31"
    }
  ]
}
```

The answer lists every event as `ACCEPTED`, `DUPLICATE` or `REJECTED` with a reason:
`{"results":[{"index":0,"eventId":"evt-0001","status":"ACCEPTED"}]}`. Rules:
[JSON schema](docs/api/ar-events.schema.json); other answers:
[architecture](docs/ARCHITECTURE.md#intake-answers).

A few seconds later the subscriber applies each accepted event to the invoice ledger and recalculates
the account's credit status. The event record then reads `APPLIED`, `STALE` or `FAILED` with a
reason. What each event type does: [architecture](docs/ARCHITECTURE.md#what-an-event-does-to-the-ledger).

## Try the quote gate

1. Create an account on hold (the layouts show credit fields read-only, to you as well), then open
   the org:

   ```bash
   sf data create record --target-org quote-to-cash-credit-guard --sobject Account \
     --values "Name='Synthetic Buyer' Credit_Status__c=Hold"
   ```

2. Add an opportunity, then a quote with a line discounted by 20%.
3. Set the quote status to `Accepted` and save: the credit hold message refuses it.
4. In the Approval History list, choose Submit for Approval. Approve it (you also play Finance).
5. Accept the quote. Change the discount: refused, because the approval no longer covers the quote.

## Invoice requests for the AR system

- Closing an Opportunity as Closed Won stores one `Outbound_Message__c` in the same transaction (a transactional outbox). Re-saving never makes a second one.
- The AR system pulls: `GET /services/apexrest/ar/v1/outbox?limit=50`, then confirms with `POST /services/apexrest/ar/v1/outbox/ack` (`[{"messageKey":"...","result":"SENT|FAILED","error":"..."}]`). A failed send is retried after 1, 2, 4 and 8 minutes; the fifth failure makes the message DEAD. Only `AR_Integration` may call it ([ADR 0023](docs/adr/0023-transactional-outbox-pull.md)).

## See the credit panel

- The `creditPanel` Lightning web component shows on the Account and Quote record pages: a credit status badge (Good, Watch or Hold), the past-due amount, up to 10 open invoices and the last 10 AR events ([ADR 0022](docs/adr/0022-credit-panel.md)).
- It is read-only. The Apex class `CreditPanelController` reads in user mode (`with sharing`, `WITH USER_MODE`), so a rep sees only the accounts they may see.
- AR events are raw integration data. Only users who may read `AR_Event__c` (admins and the integration user) see them; for everyone else the panel says so.
- ![Credit panel on a Hold account](docs/img/credit-panel.png)
- Jest tests: `npm run test:unit`. Apex tests: `bash scripts/run-apex-tests.sh`.

## Knowledge articles for collections agents

- `setup.sh` turns on Lightning Knowledge (scratch org feature `Knowledge`) and publishes three synthetic how-to articles: "Offer a payment plan", "Handle an invoice dispute", "Release a credit hold" (record type `Collections_How_To`). Check: `sf data query -q "SELECT COUNT() FROM Knowledge__kav WHERE PublishStatus = 'Online'"` returns 3.
- The Case page has the Knowledge component and `Collections_Agent` can read the articles ([ADR 0024](docs/adr/0024-knowledge-articles.md)).
- The Case page also has the `collectionsHowToArticles` component, which lists the three articles with links (the standard component only searches). ![Case page with the how-to list](docs/img/knowledge.png)

## Try a collections case

1. Open the app **Collections Console**, open the Omni-Channel widget at the bottom left and choose
   `Collections Available`.
2. Create an account and a past-due invoice (or post an `INVOICE_PAST_DUE` event):

   ```bash
   account=$(sf data create record --target-org quote-to-cash-credit-guard --sobject Account \
     --values "Name='Synthetic Buyer' AR_Customer_Id__c=C-200" --json |
     node -pe 'JSON.parse(require("fs").readFileSync(0)).result.id')
   sf data create record --target-org quote-to-cash-credit-guard --sobject Invoice__c \
     --values "Invoice_Number__c=INV-2001 Account__c=$account Open_Balance__c=500 Status__c=Past_Due"
   ```

3. The case appears in the Omni-Channel inbox. Accept it. The Related tab shows both milestones with
   their target dates; the details show the invoice and the entitlement.
4. Set the invoice status to `Paid` (or post the payment). The case closes and both milestones show
   a completion date.

## How to test

Everything at once, against the project scratch org (create it first with `scripts/setup.sh`):

```bash
bash scripts/verify-local.sh    # lint, format, Node tests, Code Analyzer, deploy, Apex tests, gate,
                                # a live check of the integration user and the demo replay
```

It prints one pass/fail table and keeps full logs in `test-results/verify/`. One check at a time:

```bash
npm test                        # Node tests
npm run lint && npm run format:check
bash scripts/run-apex-tests.sh  # Apex tests and the 90% gate on config/critical-classes.json
node scripts/check-integration-access.mjs   # JWT sign-in, events applied, a case opened and closed
bash scripts/check-demo.sh                  # resets the demo records, replays twice, compares
sf code-analyzer run --workspace . --target force-app --target scripts --target tests --target tools \
  --config-file code-analyzer.yml --severity-threshold 2
```

Code Analyzer needs the `code-analyzer` CLI plugin, Java 11 or later and Python 3.

## CI

The repository is public since 2026-12-09. Every push to `main` runs the static checks on GitHub. The
scratch-org job runs only when started by hand, and needs the Dev Hub secrets, which are not set; until
then `scripts/verify-local.sh` runs it locally
([ADR 0009](docs/adr/0009-local-verification-until-public.md)).

The workflow runs lint, Prettier, Node tests and Salesforce Code Analyzer (fails on severity 1 or 2),
then creates a scratch org with a JWT login, deploys, runs Apex tests, applies the coverage gate and
deletes the org. Setup of the secrets: [docs/ci-setup.md](docs/ci-setup.md).

What GitHub has shown so far (2026-12-04, when pull requests still started runs): lint, format,
tests and Code Analyzer passed on a small pull request and failed on a deliberate SOQL injection.
The scratch-org job has never passed there, because the Dev Hub secrets are not set.

### How this maps to DevOps Center or Copado

| Here | DevOps Center / Copado idea |
|---|---|
| Branch and pull request | Work item with a change branch |
| Static checks on every pull request | Quality gate before promotion |
| Fresh scratch org, deploy, tests | Validation deployment |
| Per-class coverage gate | Test coverage gate |
| Merge to `main` | Promotion to the next stage |

The table describes the workflow as designed for pull requests. This project has no sandbox or production stage, so it does not show multi-stage promotion.

## Scratch org definition

[`config/project-scratch-def.json`](config/project-scratch-def.json): edition `Developer`, feature
`Entitlements`; settings `quoteSettings.enableQuote`, `omniChannelSettings.enableOmniChannel`,
`entitlementSettings.enableEntitlements` and `lightningExperienceSettings.enableS1DesktopEnabled`.

Sources, looked up on 2026-12-03:

- [Scratch Org Features](https://developer.salesforce.com/docs/platform/sfdx-dev/guide/sfdx-dev-scratch-orgs-def-file-config-values.html)
  (`Entitlements`)
- [Scratch Org Settings](https://developer.salesforce.com/docs/platform/sfdx-dev/guide/sfdx-dev-scratch-orgs-settings.html)
  and [QuoteSettings](https://developer.salesforce.com/docs/atlas.en-us.api_meta.meta/api_meta/meta_quotessettings.htm)
  (`enableQuote`, `enableOmniChannel`)

Those pages were checked through search results, not opened in full. No search result confirmed
`entitlementSettings.enableEntitlements`, so the real check is the org: scratch org creation applied
all settings without error on 2026-12-03, and `Quote`, `Entitlement`, `SlaProcess` and
`ServiceChannel` could be queried.

## CPQ (optional org)

The real Salesforce CPQ package (262.4) runs in a separate scratch org. This is the real Salesforce CPQ package, not an imitation, and the main org stays free of it. One command builds the org:

```bash
bash scripts/setup-cpq.sh                        # org qtc-cpq: package, project, price check, catalogue
ORG_ALIAS=qtc-cpq bash scripts/cpq/load-catalog.sh   # the catalogue alone
```

The catalogue is synthetic, generic data in `data/cpq/`:

| What | Configuration |
|---|---|
| Products | Ad Campaign Package (bundle parent), Sponsored Listings, Display Ads, Campaign Analytics, Onboarding Service (one-off), priced in USD |
| Bundle | Ad Campaign Package with Sponsored Listings (required), Display Ads (optional) and Campaign Analytics (optional) |
| Discount schedule | Volume tiers on Sponsored Listings: 1-9 units 0%, 10-49 units 5%, 50 or more 10% |
| Price rule | When Campaign Analytics is on a quote with Display Ads, its special price is 0 (bundled free) |

Running the load again updates the same records and creates no duplicates: every record has a unique external ID ([ADR 0018](docs/adr/0018-cpq-catalogue-upsert-by-external-id.md)).

CPQ calculates as Salesforce's platform integration user, which a new org does not let read price rules; the load gives that user read access first ([ADR 0019](docs/adr/0019-cpq-calculating-user-access.md)).

The setup also has CPQ calculate a synthetic quote through its Quote API, with no browser step ([ADR 0003](docs/adr/0003-cpq-real-package-or-nothing.md)). The quote line editor was not tried.

The CPQ org also has the Finance credit gate on a CPQ quote ([ADR 0021](docs/adr/0021-cpq-quote-credit-gate.md)). It is configuration in `cpq-app/`, as on a standard Quote: formula fields for the account's credit status and past-due amount, an approval process `SBQQ__Quote__c.Finance_Credit_Approval` with the same entry criteria and approvers, and a validation rule that blocks status Accepted for a Hold account without a current approval. `bash scripts/setup-cpq.sh` deploys it (step `scripts/cpq/configure-quote-gate.sh`), and `sf apex run test --target-org qtc-cpq --class-names CpqQuoteGateTest` proves it. The main org source has no CPQ object, so `bash scripts/setup.sh` still works without the package.

### Golden-quote price check

```bash
npm run cpq:golden      # needs the qtc-cpq org with the catalogue loaded
```

Five fixed quotes in `fixtures/cpq/golden-quotes.json` have prices worked out by hand (the arithmetic is in the file). The command builds each quote in the CPQ org, has CPQ calculate it, compares every line and the quote total to the cent, prints a PASS/FAIL table, exits non-zero on a mismatch and deletes the quotes. A change to a tier, price rule or list price that changes prices fails it; [docs/cpq-golden.md](docs/cpq-golden.md) shows a deliberate break. It is not part of `verify-local.sh`, because the main org has no CPQ ([ADR 0020](docs/adr/0020-cpq-golden-quote-check.md)).

## Architecture and decisions

[Architecture](docs/ARCHITECTURE.md) · [Security and sharing](docs/security.md) · [Decision records](docs/adr/)

| Start with | Decision |
|---|---|
| [ADR 0001](docs/adr/0001-configure-first.md) | Configure first, build only the integration core |
| [ADR 0002](docs/adr/0002-two-layer-idempotency.md) | Idempotency at intake and again at the ledger |
| [ADR 0012](docs/adr/0012-intake-insert-and-all-or-nothing.md) | Why intake inserts instead of upserting |
| [ADR 0014](docs/adr/0014-quote-gate.md) | What the quote gate stops, and what it leaves open |

## Known limits

- The AR platform is a replay script. The contract (a sequence per invoice and absolute balances) is
  an assumption to confirm with a real vendor.
- Nothing detects a sender that stops sending.
- Only Hold blocks a quote; Watch and discount only send it to Finance
  ([open items](docs/security.md#quote-gate)).
- Omni-Channel routes by queue, not by skill.
