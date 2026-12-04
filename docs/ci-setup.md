# CI setup

The `static-checks` job needs no secrets. The `scratch-org-tests` job (pull requests to `main`) logs
in to the Dev Hub with the OAuth 2.0 JWT bearer flow. The repository owner sets this up once.

## 1. Key pair

Run outside the repository, so the key cannot be committed:

```bash
openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=ci-devhub" \
  -keyout devhub.key -out devhub.crt
```

## 2. App in the Dev Hub

In Setup, create an external client app (or connected app):

- Enable OAuth, with the scopes "Manage user data via APIs (api)" and "Perform requests at any time
  (refresh_token, offline_access)".
- Enable the JWT bearer flow and upload `devhub.crt`.
- Pre-authorise only the CI user's profile or permission set.

Use a Dev Hub user with only the permissions needed to create and delete scratch orgs, if you can.

## 3. Repository secrets

| Secret | Value |
|---|---|
| `SF_DEVHUB_CONSUMER_KEY` | Consumer key of the app |
| `SF_DEVHUB_USERNAME` | Dev Hub username for CI |
| `SF_DEVHUB_JWT_KEY` | Full contents of `devhub.key` |

```bash
gh secret set SF_DEVHUB_CONSUMER_KEY
gh secret set SF_DEVHUB_USERNAME
gh secret set SF_DEVHUB_JWT_KEY < devhub.key
```

Then delete the local `devhub.key`.

## What to know

- Code in a pull request runs while the runner is logged in to the Dev Hub. Keep the repository
  private, and read changes to `scripts/` and `.github/` before you push someone else's branch.
  Pull requests from forks do not receive the secrets, so the job fails for them.
- Each run uses one of the Dev Hub's daily scratch orgs and deletes it afterwards. Runs queue one at
  a time, and `setup.sh` refuses to create an org when fewer than 3 remain.
- Make both jobs required checks on `main` if your GitHub plan allows branch protection.
