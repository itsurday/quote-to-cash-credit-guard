#!/usr/bin/env bash
# One command to a separate scratch org with the CPQ package and the whole project (ADR 0003):
#   bash scripts/setup-cpq.sh
# It is scripts/setup.sh with another org and definition, plus the package step before the deploy,
# then checks that CPQ calculates a price headlessly (scripts/cpq/price-check.sh) and ends by loading
# the catalogue in data/cpq (scripts/cpq/load-catalog.sh, ADR 0018).
# The main org stays CPQ-free and stays the default org.
#
# Settings (environment variables):
#   CPQ_ORG_ALIAS    alias of the CPQ scratch org (default: qtc-cpq)
#   CPQ_SECRETS_DIR  its key and connection details (default: .secrets/cpq, ignored by Git)
#   DEV_HUB, DURATION_DAYS, ALLOW_CREATE: as in scripts/setup.sh
# ORG_ALIAS and SECRETS_DIR are deliberately not read, so a caller's settings for the main org cannot
# reach this one.
set -euo pipefail

cd "$(dirname "$0")/.."

export ORG_ALIAS="${CPQ_ORG_ALIAS:-qtc-cpq}"
export SCRATCH_DEF=config/cpq-scratch-def.json
export AFTER_ORG_SCRIPT=scripts/cpq/install-package.sh
export SET_DEFAULT=false
# The key pair and connection details belong to one org each.
export SECRETS_DIR="${CPQ_SECRETS_DIR:-.secrets/cpq}"

bash scripts/setup.sh
# The org is only usable for the CPQ work if the package can price a quote without a person.
bash scripts/cpq/price-check.sh
bash scripts/cpq/load-catalog.sh
bash scripts/cpq/configure-quote-gate.sh
