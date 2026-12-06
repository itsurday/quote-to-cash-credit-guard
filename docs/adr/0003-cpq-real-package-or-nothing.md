# ADR 0003: CPQ: real package or nothing

- Status: Accepted. Spike **passed** on 2026-12-03.
- Date: 2026-12-03

## Context

CPQ is the target role's largest required skill. CPQ is a licensed managed package. A community
repository shows that it can be installed in a scratch org, but this Dev Hub's licence is unverified.

## Decision

On day 1, try the install for at most half a day: scratch-org CPQ feature, `sf package install`, CPQ
permission set licence.

- Pass: week 2 adds one bundle, one price rule and one discount schedule (records kept in Git and
  loaded with a data plan) and a golden-quote check. The credit guard reads quotes through a
  `QuoteSource` interface.
- Fail: no imitation pricing engine. The README states the gap and why.

## Spike result: PASS

Time used: about 15 minutes of the half-day box, research included (about 22:15 to 22:29 US Central).
Salesforce CLI 2.159.7.

### Steps

1. Definition file [`config/cpq-scratch-def.json`](../../config/cpq-scratch-def.json): edition
   `Developer`, feature `CPQ`.
2. Package version: **Salesforce CPQ Summer '26, 262.4**, ID `04tal000007EVZNAA4`, read on 2026-12-03
   from <https://install.steelbrick.com/installcpq> (the page needs a browser to show the links).
3. Create the org, install, assign the licence and permission sets:

```bash
sf org create scratch --target-dev-hub dev-hub --definition-file config/cpq-scratch-def.json \
  --alias qtc-cpq-spike --duration-days 1 --wait 9
sf package install --package 04tal000007EVZNAA4 --target-org qtc-cpq-spike \
  --security-type AllUsers --wait 9 --publish-wait 5 --no-prompt
sf org assign permsetlicense --name SalesforceCPQ_CPQStandardPerm --target-org qtc-cpq-spike
sf org assign permset --name SBQQ__SteelBrickCPQPSLAccess --name SBQQ__SteelBrickCPQAdmin \
  --target-org qtc-cpq-spike
```

### Evidence

| Check | Result |
|---|---|
| Scratch org with feature `CPQ` | Created, 16 seconds |
| `sf package install` | `Successfully installed package [04tal000007EVZNAA4]`, about 5 minutes |
| `sf package installed list` | Salesforce CPQ, namespace `SBQQ`, version 262.4.0.1 |
| Permission set licences in the org | `SalesforceCPQ_CPQStandardPerm` (4), `SalesforceCPQ_CPQAAPerm` (4) |
| Licence and permission set assignment | Succeeded |
| `sf data create record --sobject SBQQ__Quote__c --values "SBQQ__Status__c=Draft"` | Created quote `Q-00000` |

There were no errors. The only warning was about future capitalisation of record type names.

### Not checked

- **Price calculation** (answered below, under "Week 2: price calculation"). A community guide says the package's calculation service must be authorised
  once in the browser (Installed Packages, Configure, Pricing and Calculation). A golden-quote check
  that runs in CI depends on how that works without a person. Test this first in week 2.
- Advanced Approvals was not installed.

The spike org was deleted straight afterwards.

## Week 2: price calculation

Outcome: **(a)**. The CPQ Quote API prices a quote through Apex REST on a new scratch org. Nobody
opened a browser, and the calculation service was never authorised. Checked on 2026-12-05 with
package 262.4.0.1. Time used: about half an hour of the one-session box.

### How to repeat it

```bash
bash scripts/setup-cpq.sh                       # org qtc-cpq: package, access, project, then the check
ORG_ALIAS=qtc-cpq bash scripts/cpq/price-check.sh   # the check alone
```

The check ([`price-check.sh`](../../scripts/cpq/price-check.sh)) creates one synthetic product, quote
and quote line with [anonymous Apex](../../scripts/apex/cpq-quote.apex), then makes two calls:

```bash
sf api request rest "services/apexrest/SBQQ/ServiceRouter?reader=SBQQ.QuoteAPI.QuoteReader&uid=<quote id>"   --target-org qtc-cpq
sf api request rest "services/apexrest/SBQQ/ServiceRouter?loader=SBQQ.QuoteAPI.QuoteCalculator"   --method PATCH --header "Content-Type:application/json" --body @calculate.json --target-org qtc-cpq
```

`calculate.json` is `{"context": "<the string form of {\"quote\": <the model that was read>}>"}`.

### Evidence

One product at list price 100, one line, quantity 3.

| Step | Line list price | Line net price | Quote net amount |
|---|---|---|---|
| Right after the Apex insert | empty | empty | 0 |
| Answer of `QuoteCalculator` | 100 | 100 | **300** |
| Same, with `SBQQ__Discount__c` = 10 put on the line that was read | 100 | **90** | **270** |
| Stored record after posting that answer to `SBQQ.QuoteAPI.QuoteSaver` | 100 | 90 | 270 |

The save is `POST services/apexrest/SBQQ/ServiceRouter` with
`{"saver": "SBQQ.QuoteAPI.QuoteSaver", "model": "<the string form of the calculated model>"}`. It was
tried by hand once; the repeatable check does not save.

Seen as well: the package also priced the new quote by itself a little later
(`QueueableCalculatorService` jobs completed, stored net amount 300), again with no authorisation.

### Names and sources

`SBQQ.ServiceRouter`, `SBQQ.QuoteAPI.QuoteReader`, `QuoteCalculator` and `QuoteSaver` are the names in
the CPQ developer guide
([Calculate Quote API](https://developer.salesforce.com/docs/revenue/cpq-developer-guide/guide/cpq-quote-api-calculate-final.html)).
That site refused automated fetching, so the guide was seen only as search result text. The context
shape was read in Salesforce Labs'
[CPQAPI.cls](https://github.com/SalesforceLabs/CPQB2BConnector/blob/master/classes/CPQAPI.cls). The
real check is the table above.

### Not checked

- The quote line editor and other browser screens. They may still ask for the authorisation.
- Price rules, discount schedules and bundles. Only list price and a line discount were calculated.
  (Later the same day: a price rule needs more access, see [ADR 0019](0019-cpq-calculating-user-access.md).)
- Large quotes, where the package splits the calculation.

Options (b), a headless browser step to authorise the service, and (c) were not needed.

## Consequences

- Week 2 may add the CPQ bundle, price rule, discount schedule and golden-quote check. The check can
  run headless: read, calculate and compare through the Quote API. It must not rely on the package's
  background calculation, whose timing it does not control.
- The CPQ org is separate (`qtc-cpq`, [`setup-cpq.sh`](../../scripts/setup-cpq.sh)). It is the project
  setup with the CPQ definition and a package step before the deploy.
- Week 1 does not depend on CPQ. The main scratch definition does not include the feature.
- The CPQ evidence is real or absent, never faked.
