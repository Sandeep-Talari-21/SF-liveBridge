# Salesforce CI/CD Pipeline

How SF-liveBridge validates and deploys Salesforce changes with **GitHub Actions** and the **Salesforce CLI**.

| | |
|---|---|
| **Target** | One Salesforce Developer Edition org (SIT) |
| **Deploy branch** | `develop` |
| **Validate** | Quick validate on every pull request into `develop` |
| **Deploy** | Quick deploy when the pull request is merged |
| **Login** | JWT Bearer Flow (no password stored) |

---

## 1. How it works

```mermaid
flowchart TD
  A["Open or update a PR into develop"] --> B["Code quality: Code Analyzer"]
  B -->|Critical or High found| X["PR blocked"]
  B -->|pass| C["Delta: find changed metadata"]
  C --> E["Quick validate: check-only deploy + all local tests"]
  E -->|fail| X
  E -->|pass| S["Save the validation ID"]
  S --> G["Merge the PR"]
  G --> H{"Saved ID found?"}
  H -->|yes| Q["Quick deploy"]
  H -->|no| N["Delta deploy with all local tests"]
  Q -->|refused| N
  Q -->|success| L["Live in SIT"]
  N -->|success| L
```

### Quick validate (on the pull request)

A **check-only** deployment. The org compiles the changes and runs the tests, then saves nothing.

| What | Scope |
|---|---|
| Metadata checked | **Only what the PR changed**: added, modified and deleted components in `force-app` |
| Apex tests run | **All local tests** (`RunLocalTests`): new and existing ones, excluding managed package tests |
| Coverage | Salesforce rejects the validation if Apex coverage is below 75% |
| Result | A validation ID, saved on GitHub for the quick deploy |

If a PR changes no Salesforce metadata (for example, only documentation), the validation step is skipped and the check passes.

### Quick deploy (on merge)

Deploys the already validated changes using the saved ID, **without running the tests again**.

Salesforce accepts it only if the validation:

- succeeded and ran Apex tests
- is less than 10 days old
- was run against the same org, with no conflicting change to the org since

**Safety net:** if there is no saved ID, or Salesforce refuses the quick deploy, the pipeline runs a normal delta deployment with all local tests.

### Code quality (before validation)

[Salesforce Code Analyzer](https://developer.salesforce.com/docs/platform/salesforce-code-analyzer/overview) scans `force-app` without needing an org.

- Fails on **Critical** (1) and **High** (2) findings
- Reports lower severities without failing
- Attaches an HTML and JSON report to the workflow run

Validation starts only if this scan passes.

---

## 2. Files

| File | Role |
|---|---|
| [`.github/workflows/sit.yml`](../../.github/workflows/sit.yml) | Triggers: PR into `develop` validates, merge deploys |
| [`.github/workflows/salesforce-pipeline.yml`](../../.github/workflows/salesforce-pipeline.yml) | Reusable worker: login, delta, quick validate, quick deploy |
| [`.github/workflows/code-quality.yml`](../../.github/workflows/code-quality.yml) | Reusable Code Analyzer scan |
| [`scripts/ci/run-deploy.sh`](../../scripts/ci/run-deploy.sh) | Prints a readable summary of validation and deployment results |

### Tools on the runner

| Tool | Version | Purpose |
|---|---|---|
| Node.js | 22 | required by the Salesforce CLI |
| Salesforce CLI | 2.x | login, validate, deploy |
| sfdx-git-delta | 6.45.1 | turns a Git diff into deployment manifests |
| Code Analyzer | 5.x | static analysis (uses Java 17 and Python 3.12) |

---

## 3. Setup from scratch

### 3.1 Create a key and certificate

Keep them **outside the repository**.

```bash
mkdir -p ~/.sf-jwt-keys/sit && chmod 700 ~/.sf-jwt-keys ~/.sf-jwt-keys/sit
cd ~/.sf-jwt-keys/sit
openssl genrsa -out server.key 2048
chmod 600 server.key
openssl req -new -x509 -key server.key -out server.crt -days 1095 -subj "/CN=GitHub-CICD-SIT"
```

| File | What it is | Where it goes |
|---|---|---|
| `server.key` | private key, signs the login request | GitHub secret. **Never commit it** |
| `server.crt` | certificate, verifies the signature | Salesforce External Client App |

The certificate expires after three years. Before then, create a new pair and replace both.

### 3.2 Create the External Client App in the org

Use a user with the **System Administrator** profile (deploying needs Modify Metadata or Modify All Data).

1. **Setup → External Client App Manager → New External Client App**
2. Distribution state: **Local**
3. Enable OAuth
   - Callback URL: `http://localhost:1717/OauthRedirect`
   - Scopes: `api` and `refresh_token, offline_access`
   - Enable **JWT Bearer Flow** and upload `server.crt`
4. **Policies → OAuth Policies:** *Admin approved users are pre-authorized*, then add the System Administrator profile
5. Copy the **Consumer Key**

### 3.3 Test the login locally

```bash
sf org login jwt \
  --client-id <consumer-key> \
  --jwt-key-file ~/.sf-jwt-keys/sit/server.key \
  --username <username> \
  --instance-url <my-domain-url> \
  --alias sit
```

### 3.4 Add the GitHub environment

Create an environment named `SIT` with these values.

| Name | Type | Value |
|---|---|---|
| `SF_JWT_KEY` | Secret | contents of `server.key` |
| `SF_CONSUMER_KEY` | Secret | consumer key |
| `SF_USERNAME` | Secret | deployment user |
| `SF_INSTANCE_URL` | Variable | the org's My Domain URL |

```bash
gh api -X PUT repos/<owner>/<repo>/environments/SIT
gh secret set SF_JWT_KEY --env SIT < ~/.sf-jwt-keys/sit/server.key
gh secret set SF_CONSUMER_KEY --env SIT --body "<consumer-key>"
gh secret set SF_USERNAME --env SIT --body "<username>"
gh variable set SF_INSTANCE_URL --env SIT --body "<my-domain-url>"
```

### 3.5 Protect the branches

**Settings → Rules → Rulesets** (available on public repositories with a free plan).

| Rule | `develop` | `main` |
|---|---|---|
| Require a pull request (0 approvals) | ✅ | ✅ |
| Block force pushes and deletion | ✅ | ✅ |
| Required checks | `code-quality / Code quality (Salesforce Code Analyzer)` and `validate / validate → SIT` | none, because no pipeline runs for `main` |

---

## 4. How the login works

```mermaid
sequenceDiagram
  participant G as GitHub runner
  participant S as Salesforce org
  Note over G: has server.key
  Note over S: has server.crt
  G->>G: Build a JWT (app, user, expiry)
  G->>G: Sign it with server.key
  G->>S: Send the signed JWT
  S->>S: Check signature, user approval and expiry
  S-->>G: Access token
  G->>S: Validate or deploy
```

The private key is never sent to Salesforce. The runner writes it to a temporary file, logs in, and deletes the file.

---

## 5. Daily use

```bash
git checkout develop && git pull
git checkout -b feature/<name>

# make changes in force-app, including Apex tests

git add -A
git commit -m "Describe the change"
git push -u origin feature/<name>
gh pr create --base develop
```

1. Watch the checks on the pull request.
2. If one fails, fix it and push to the same branch. The checks run again.
3. Merge when both are green. The quick deploy starts automatically.

Make changes through Git, not directly in the org. Manual changes are not detected by the pipeline and can be overwritten.

---

## 6. Troubleshooting

| Problem | Cause | Fix |
|---|---|---|
| `webidl.util.markAsUncloneable is not a function` | the CLI needs a newer Node.js | use Node 22 |
| `INSUFFICIENT_ACCESS` from the Metadata API | user cannot modify metadata | use an administrator |
| External Client App Manager is missing in Setup | user is not an administrator | log in as an administrator |
| Validation fails on tests you did not change | an existing test in the org is broken | fix or remove that test |
| Coverage below 75% | untested Apex in the org or in the change | add tests |
| PR check waits forever | a required check has no pipeline for that branch | remove the requirement |
| Quick deploy refused | org changed or validation too old | handled automatically by the normal deployment |

---

## 7. Known limitations

- **One org only.** The pipeline deploys to SIT.
- **A failed deployment is not retried by the next merge.** Each deployment includes only that merge's changes. Re-run the failed job, or include the changes in a new pull request.
- **Pull requests from forks cannot validate**, because they do not receive the repository secrets.
- **LWC Jest tests are not part of the pipeline yet.**
