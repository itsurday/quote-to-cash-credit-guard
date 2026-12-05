# ADR 0018: The CPQ catalogue is JSON in Git, upserted by external ID

- Status: Accepted
- Date: 2026-12-05

## Context

A CPQ org needs a small catalogue (products, a bundle, a discount schedule, a price rule) that comes
from files in Git. Loading it twice must not create duplicates, and the records point at each other.
Most of them are in the CPQ managed package, and neither those objects nor the standard product
objects have an external ID to match on.

## Decision

- One JSON file per object in `data/cpq/`, and `data/cpq/plan.json` for the order. References use the
  other record's key, never a record ID.
- Each loaded object gets one custom field, `QTC_Key__c` (unique external ID).
- `scripts/cpq/load-catalog.sh` upserts one object per request through the REST sObject Collections
  resource (`composite/sobjects/<object>/QTC_Key__c`, all or none), sent with `sf api request rest`.
- Some fields can be set only when a record is created (the parent of a master-detail child, the
  product and price book of a price). The plan names them, and the loader leaves them out for keys
  the org already has.
- The fields and their permission set live in a second source folder, `cpq-app/`. Only the CPQ load
  deploys it, because the fields sit on objects the main org does not have.

## Options not taken

| Option | Why not |
|---|---|
| `sf data import tree` | It only inserts. A second run duplicates the catalogue, or has to be skipped as a whole, so a changed file never reaches the org |
| Delete and reload with `sf data import tree` | Products that are on a quote cannot be deleted, so it stops working as soon as the org is used |
| SFDMU plugin | Upserts well, but it is a third-party CLI plugin that every machine and CI job would have to install and trust |
| Anonymous Apex that builds the records | The catalogue would be code, not data |

## Consequences

- Running the load again updates the same records. A changed value in a file reaches the org.
- Removing a record from a file does not delete it in the org, and a field left out of a file keeps
  its value there (write `null` to clear it).
- Each object is one transaction. A failure leaves the objects before it loaded; the fix is to
  correct the file and run again.
- A change to a create-only field (moving a tier to another schedule) is ignored on an existing
  record. Give the record a new key instead.
- At most 200 records per file, the limit of one request. The catalogue is far below it.
