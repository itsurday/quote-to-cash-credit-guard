# Golden-quote price check

`npm run cpq:golden` proves that CPQ prices five fixed quotes as worked out by hand. Design:
[ADR 0020](adr/0020-cpq-golden-quote-check.md). Calculation method: [ADR 0003](adr/0003-cpq-real-package-or-nothing.md).

## Run it

```bash
bash scripts/setup-cpq.sh      # once: org qtc-cpq with the package and the catalogue
npm run cpq:golden             # ORG_ALIAS=<alias> to use another org
```

Exit code 0: every quote passed. 1: at least one price differs. 2: the check could not run
(for example the catalogue is not loaded).

## What it checks

`fixtures/cpq/golden-quotes.json`: five quotes of the Ad Campaign Package bundle. Each shows its
arithmetic and the expected net total per line and per quote.

| # | Quote | Expected | Shows |
|---|---|---|---|
| 1 | Required option only, 5 Sponsored Listings | 500.00 | 0% tier (1 to 9 units) |
| 2 | 10 Sponsored Listings | 950.00 | 5% tier |
| 3 | 50 Sponsored Listings | 4500.00 | 10% tier |
| 4 | 5 Sponsored Listings, 2 Display Ads, 2 Campaign Analytics | 900.00 | price rule sets Analytics to 0 |
| 5 | 5 Sponsored Listings, 4 Campaign Analytics | 700.00 | no Display Ads, so no price rule |

## Result on a good org (2026-12-06, package 262.4)

```text
Quote                                                       Expected      Actual  Result
1 required option only, 5 units                               500.00      500.00  PASS
2 Sponsored Listings, 10 units (5% tier)                      950.00      950.00  PASS
3 Sponsored Listings, 50 units (10% tier)                    4500.00     4500.00  PASS
4 Display Ads with Campaign Analytics (price rule)            900.00      900.00  PASS
5 Campaign Analytics without Display Ads (no price rule)      700.00      700.00  PASS
```

Exit code 0.

## Deliberate break

The 10% tier (`qtc-tier-50-and-more`) was changed to 12% in the org with
`sf data update record --sobject SBQQ__DiscountTier__c --where "QTC_Key__c=qtc-tier-50-and-more" --values "SBQQ__Discount__c=12"`.
`data/cpq/` in Git was not touched. The check:

```text
Quote                                                       Expected      Actual  Result
1 required option only, 5 units                               500.00      500.00  PASS
2 Sponsored Listings, 10 units (5% tier)                      950.00      950.00  PASS
3 Sponsored Listings, 50 units (10% tier)                    4500.00     4400.00  FAIL
4 Display Ads with Campaign Analytics (price rule)            900.00      900.00  PASS
5 Campaign Analytics without Display Ads (no price rule)      700.00      700.00  PASS

3 Sponsored Listings, 50 units (10% tier): Line QTC-SPONSORED-LISTINGS: expected 4500.00, got 4400.00
3 Sponsored Listings, 50 units (10% tier): Quote net amount: expected 4500.00, got 4400.00
```

Exit code 1. The tier was then set back to 10 and the check passed again (exit code 0). The check
deleted all its quotes and accounts each time.

## Limits

- One bundle per quote; terms other than 12 months are not covered.
- It needs `sf` and an authorised CPQ org, so it is not part of `scripts/verify-local.sh`.
- The comparison logic and request building are covered by `npm test` with a stand-in org.
