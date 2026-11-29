## Context

The repository has only `CLARIFICATIONS.md` and `ASSUMPTIONS.md`. Meridian has not replied, so the decisions in `ASSUMPTIONS.md` are fixed inputs. The one exception is C4, which the candidate has replaced with a write-only approach (D4). The target is a standalone free-trial GCP project with no organisation. Everything must be done in Terraform, apply runs manually with the deployer's user credentials (C5, C9), and there is a 5-hour hard stop.

## Goals / Non-Goals

**Goals:**
- Reach a working end-to-end slice early: Cloud Run → private Cloud SQL plus a Secret Manager read, verified by `curl /health`. The rest is hardening and polish.
- Modular Terraform where each module owns one boundary that an auditor would review.
- No secret value in the repo, in state, or reachable by the CI identity.
- Keep the risk order and cut lines so the 5-hour stop never leaves a broken deliverable.

**Non-Goals:**
- HA, read replica, PITR, CMEK, VPC Service Controls, Private Service Connect, Cloud NAT (B3, B4, C2; production recommendations in the README).
- The IAP bastion developer path (A3: documented, not built unless time remains, and nothing in the plan assumes time will remain).
- Apply from CI, more than one environment, custom domain, load balancer.
- Database schema or migrations.

## Decisions

### D1. Layout
```
app/                         Node.js API + Dockerfile + tests
terraform/bootstrap/         state bucket config (committed; its local *.tfstate is git-ignored)
terraform/modules/
  project-services/          API enablement
  network/                   VPC, subnet, PSA range + peering
  database/                  Cloud SQL instance, db, user (password_wo)
  secrets/                   2 secrets, versions (secret_data_wo), per-secret IAM
  artifact-registry/         Docker repo
  cloud-run/                 Cloud Run v2 service, public invoker
  github-wif/                pool, provider, CI SA (bonus)
terraform/envs/poc/          root: gcs backend, ephemeral passwords, app SA, wiring
terraform/spike/             Task 1 scratch config (git-ignored, deleted after the spike)
.github/workflows/           terraform-plan.yml (bonus)
Makefile                     bootstrap / init / base / image / deploy / smoke / destroy
README.md, .gitignore
.terraform.lock.hcl          committed in terraform/bootstrap/ and terraform/envs/poc/ (D10)
```
**What lives in the root, and why:**
- **Ephemeral passwords.** They must be generated exactly once per run and passed to both `database` (`password_wo`) and `secrets` (`secret_data_wo`). If each module generated its own value, the Cloud SQL password and the `db-password` secret would differ and `db` would never be `ok`.
- **Module inputs that carry these values** are declared `ephemeral = true` (and `sensitive = true`). A non-ephemeral module variable cannot accept an ephemeral value, and an ephemeral variable can only flow into write-only arguments, so the value cannot leak into state through a module.
- **App service account.** It is one identity used by two boundaries: `secrets` grants it access and `cloud-run` runs as it. Declaring it in the root keeps that identity visible in one place for review instead of hiding it inside one consumer. (Terraform resolves references per resource, not per module, so this is a matter of clarity, not a dependency cycle.)

*Alternative:* one flat root. Rejected because modules were asked for, and splitting by boundary makes the review clearer.

### D2. Compute: Cloud Run v2, Direct VPC egress (C1, B4, C7)
`google_cloud_run_v2_service`: `vpc_access.network_interfaces` on the dedicated subnet, `egress = PRIVATE_RANGES_ONLY`, `ingress = INGRESS_TRAFFIC_ALL`, `allUsers` → `roles/run.invoker`, min 1 / max 2 instances, `deletion_protection = false`. Min 1 keeps a warm instance until the review is over, so the reviewer's first `curl` doesn't hit a cold start. **Cost:** one idle instance (1 vCPU, 512 MiB, CPU allocated only during requests) is billed at the idle rate, roughly US$7–10/month at list price, small next to Cloud SQL. The README states the figure from the pricing calculator. After the review the stack is destroyed (C10). If it has to stay up longer, set `min_instance_count = 0`. Env vars: `CANDIDATE_NAME`, `COMMIT_SHA`, `REGION`, `DB_HOST`, `DB_NAME`, `DB_USER`, `GCP_PROJECT`, `DB_PASSWORD_SECRET`, `API_TOKEN_SECRET`. These hold secret IDs, never secret values.

### D3. Private Cloud SQL (A1, A3, B3, C2)
- `network`: custom-mode VPC, one subnet with Private Google Access and a `/24` primary range (`var.subnet_cidr`, default `10.10.0.0/24`). Direct VPC egress needs at least `/26`, and a variable validation rejects anything smaller. Also on the VPC: a `/20` `VPC_PEERING` global address, and `google_service_networking_connection` with `deletion_policy = "ABANDON"` so destroy doesn't hang on peering removal.
- `database`: `POSTGRES_16`, `edition = "ENTERPRISE"` set explicitly, `ZONAL`, `var.db_tier` (default `db-f1-micro`), `ipv4_enabled = false`, `private_network`, no authorised networks, `ssl_mode = ENCRYPTED_ONLY`, `deletion_protection = false`, `depends_on` the PSA connection.
  - **Why the edition is explicit:** for PostgreSQL 16+, Cloud SQL defaults to Enterprise Plus, which rejects shared-core tiers such as `db-f1-micro`. A `lifecycle.precondition` fails the plan if a `db-f1-*`/`db-g1-*` tier is paired with any edition other than `ENTERPRISE`.
- "Reachable only by the app": at the network level, only resources inside the dedicated VPC can reach the private IP, and Cloud Run is the only compute there. To authenticate, a client needs the password, and only the app SA (plus the project owner) can read it. The README says this is enforced by network placement plus credential custody. It is not per-workload firewalling.
*Alternative:* Cloud SQL Node connector with IAM DB auth. It's stronger, but adds IAM user setup and a library, which is risky within 5 hours. It goes in the README as the production step.

### D4. Secrets kept out of state (replaces C4; approved)
- Root declares `ephemeral "random_password" "db"` and `ephemeral "random_password" "api_token"`.
- `google_sql_user.password_wo = ephemeral.random_password.db.result` and `google_secret_manager_secret_version.secret_data_wo = ephemeral.random_password.db.result`. Both have `*_wo_version = var.secret_version` (default 1).
- An ephemeral value is regenerated on every run, but write-only arguments are sent only when `*_wo_version` changes. Both consumers therefore receive the same value in the apply that creates them, or that bumps `secret_version`. Rotation means bumping `secret_version`, which updates both in one apply.
- **Same-apply rule (found during deployment):** `module.database` and `module.secrets` must always be in the same apply. A targeted apply of only one of them (for example, the database first and the secrets later) would write two different ephemeral values at the same `*_wo_version`. If an apply fails between the two, or they ever diverge, the recovery is to bump `secret_version` and apply both together.
- Secrets use user-managed replication in `var.region` only (B1). The app SA gets `roles/secretmanager.secretAccessor` on each secret resource, with no project-level binding.
- **Risk to verify first (Task 1):** (a) the pinned provider (D10) supports `password_wo` on `google_sql_user` and `secret_data_wo` on `google_secret_manager_secret_version`, and Terraform ≥ 1.11 accepts the write-only and ephemeral constructs; (b) the state file contains neither value; (c) a plan run by an identity without `secretAccessor` refreshes the secret version without calling `:access`. **Result (spike, 2026-11-29): all three passed.** (a) google 7.46.2 exposes both arguments as write-only. (b) After apply, the 24-character secret value appeared 0 times in the state file, and `secret_data`/`secret_data_wo` were `null`. (c) A service account with only `roles/viewer` was refused `secretmanager.versions.access` (control check). Impersonating that account, `terraform plan` refreshed the secret and its version with `No changes`. The fallback below was not used. **Fallback if (a) or (c) fails:** keep C4 as originally written and give the CI SA read on the state bucket and accessor on the versions, documented as a known gap. The candidate agreed to this fallback.

### D5. Health handler (C3, C6)
- Express. `GET /health` is the only route. Any other path, and any other method on `/health`, returns 404.
- **Step 1, secret reads (C3: both secrets, every request).** `accessSecretVersion(API_TOKEN_SECRET/versions/latest)` and `accessSecretVersion(DB_PASSWORD_SECRET/versions/latest)` run in parallel, each with a 3 s call timeout.
  - `secret` = `ok` only if **both** reads succeeded during this request, otherwise `error`.
  - The DB password value just read is stored as the "current password" for the pool. It is not cached between requests as a substitute for the read: every request reads it again.
- **Step 2, DB query.** `SELECT 1` on a `pg.Pool`, using `max: 2`, `connectionTimeoutMillis: 3000`, `query_timeout: 3000` and `ssl: { rejectUnauthorized: false }` (gap noted in Risks).
  - The pool's `password` option is a function that returns the current password. New connections therefore always use the value read most recently.
  - If no password has ever been read successfully, the query is not attempted and `db` = `error`.
  - `db` = `ok` only if the query returned during this request, otherwise `error`.
  - The DB check runs after the reads because, on a cold instance, the first connection needs the password.
- **Why 3 s:** the first request on a new instance pays for the Secret Manager client's channel setup, plus a TLS handshake and authentication to Cloud SQL. 3 s covers that, so a cold start doesn't report `error`. In the worst case, the reads and the query run one after the other, and the endpoint answers in about 6 s.
- **Bounded connections.** With max 2 connections per instance and max 2 instances, there are at most 4 connections to `db-f1-micro`. That protects the instance's small connection limit from traffic on the public endpoint. A request that waits for a pool client longer than the timeout reports `db` = `error` instead of hanging.
- **Fixed key order.** The body is always built as `candidate, commit, region, db, secret`. The response is always HTTP 200, and failures show only in the field values (an open question for Meridian).
- **Logging.** Errors go to stdout as single-line JSON with a `severity` field, so Cloud Logging parses them. Secret values and the full error objects from Secret Manager calls are never logged.
- **Client recovery (found in local testing).** When credential lookup fails, the Secret Manager client caches the failed initialisation and leaves internal promises rejected with no handler. Node then exits the process. The reader therefore drops and recreates the client after any failed read, and `server.js` logs `unhandledRejection` instead of exiting. A transient auth error yields `secret: "error"` for that request; it does not take the instance down.
- **No defaults.** `ok` is never a default or fallback. Each field starts as `error` and changes to `ok` only after its awaited call succeeds in that request.

*Alternative:* mount secrets as Cloud Run env vars, or read the DB password once at startup. Both were rejected because neither proves a Secret Manager read on each request, which C3 requires.

### D6. Build and deploy order
Cloud Run needs an image before it can be created, so the deploy runs in this order:
1. `make base`: `terraform apply -target=module.project_services -target=module.artifact_registry`
2. `make image`: fails immediately if `git status --porcelain` prints anything. Otherwise it runs `gcloud builds submit app --tag $REPO/health:$(git rev-parse --short HEAD)`. The working rule is to commit and push first, then build. That way the tag always names a commit that exists on the remote, and the image matches it exactly.
   - Cloud Build requires `cloudbuild.googleapis.com`, which `project-services` enables.
   - **Build identity (found during deployment):** builds run as a dedicated `meridian-poc-build` SA from the `artifact-registry` module, not as the Compute Engine default SA. On this project the default SA couldn't read the source bucket, and widening it would widen every VM's default identity. The build SA has `logging.logWriter`, `artifactregistry.writer` on the repository only, and `storage.objectViewer` on a Terraform-managed staging bucket (`<project>-build-staging`, objects deleted after 7 days). `app/cloudbuild.yaml` sets `logging: CLOUD_LOGGING_ONLY`, which a custom build SA requires, and `app/.gcloudignore` keeps `node_modules` out of the upload.
   - **Fallback:** if `gcloud builds submit` is still failing after 10 minutes of trying (for example, missing permissions on the default build service account, or quota on a free-trial project), switch to `make image-docker`. That target runs the same clean-tree check, then `gcloud auth configure-docker <region>-docker.pkg.dev`, `docker build` and `docker push` with the same tag. It uses the deployer's user credentials, not a key.
3. `make deploy`: full `terraform apply -var image_tag=<sha>`
4. `make smoke`: `curl` the health URL and assert the keys and values with `jq`

`image_tag` is also `COMMIT_SHA`, so `commit` always identifies the image that is running.

### D7. CI (A2, C9; bonus)
- `github-wif`: pool plus an OIDC provider with `attribute_condition = "assertion.repository_id == '<id>'"`. The `principalSet` limited to that repository ID gets `workloadIdentityUser` on the CI SA.
- CI SA roles: `roles/viewer`, `roles/iam.securityReviewer`, and `roles/storage.objectViewer` on the state bucket only.
- Workflow: runs on `pull_request` for `terraform/**`, with `id-token: write`. Steps: `google-github-actions/auth` (provider and SA from repo *variables*), `fmt -check -recursive`, `init -backend-config`, `validate`, `plan -lock=false -input=false`, and the plan posted as a step summary.
- In CI, `image_tag` is the PR head commit's first 7 characters. The plan therefore shows the image that would run if the PR were merged and deployed. `github_repository_id` comes from `github.repository_id`; the other inputs come from repository variables, none of which is a credential.
- `-lock=false` is used because the CI SA has no write access on the bucket. Only one operator applies, so this is acceptable.

### D8. State bootstrap (C5)
`terraform/bootstrap` creates the bucket in `var.region`: versioning, uniform access, public access prevention enforced. It also enables `storage` and `serviceusage`. The deployer runs it with `gcloud auth application-default login`. The root uses `backend "gcs" {}` with `-backend-config=bucket=...`. Bootstrap state stays local and git-ignored. Its `.terraform.lock.hcl` is committed (D10).

### D9. Variables
`project_id`, `region` (default `europe-west1`, validated to `startswith("europe-")`), `name_prefix` (default `meridian-poc`), `candidate_name`, `image_tag`, `db_tier`, `subnet_cidr`, `secret_version`, `github_repository_id`, `state_bucket`. Default labels are `env=poc`, `managed-by=terraform`.

### D10. Versions and lock files
- Every `versions.tf` (the root, the bootstrap and each module) declares `required_version = ">= 1.11"`. That is the first Terraform release with write-only arguments. Ephemeral resources arrived in 1.10.
- `hashicorp/google` is pinned `~> 7.46`. **Verified in the Task 1 spike:** 7.46.2 exposes `password_wo` + `password_wo_version` on `google_sql_user` and `secret_data_wo` + `secret_data_wo_version` on `google_secret_manager_secret_version`, both flagged `write_only` in `terraform providers schema -json`. Lock files record google 7.46.2 and random 3.9.1.
- `hashicorp/random` is pinned `~> 3.7`, for `ephemeral "random_password"`.
- `.terraform.lock.hcl` is committed for `terraform/bootstrap` and `terraform/envs/poc`. It is generated with `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64`, so CI and reviewers' laptops use the same verified provider builds. `.gitignore` excludes `.terraform/` but not the lock file.

## Risks / Trade-offs

Ordered by how early they are tackled:
- [Write-only/ephemeral support or CI refresh behaviour differs from expectation] → 20-minute spike in Task 1, before anything else depends on it. Fallback is defined in D4.
- [Free-trial project: billing, quota, or API enablement delays] → Bootstrap and API enablement are Task 2, so failures surface in the first hour.
- [PSA + Cloud SQL create takes 10–15 min and peering can block destroy] → Start the DB apply early and write the app while it runs. Use `deletion_policy = "ABANDON"` on the connection.
- [Direct VPC egress → private IP connectivity or TLS issues] → Verified by the thin vertical slice (Task 4) before any polish.
- [`pg` without server certificate verification] → Traffic is encrypted and stays inside the VPC. The README names the connector or CA verification as the production fix.
- [Cloud SQL edition default rejects `db-f1-micro`] → `edition = "ENTERPRISE"` set explicitly, a precondition in the module, a schema check in Task 1, and proof at the first real apply (Task 3.4).
- [Cloud Build fails on a fresh project] → API enabled by Terraform. After 10 minutes, fall back to `docker build/push` (D6).
- [Min-instance cost while idle] → About US$7–10/month, accepted until the review. Destroyed afterwards (C10).
- [`allUsers` invoker] → Only `/health` exists, it returns no sensitive data, and max instances is capped at 2.
- [CI `roles/viewer` is broad] → It's read-only. Production would use a custom role.
- [5-hour overrun] → Cut lines are in tasks.md. The CI bonus is cut before the README is.

## Migration Plan

Greenfield. Deploy: `make bootstrap` → `make init` → `make base` → `make image` → `make deploy` → `make smoke`. Rollback: redeploy an earlier `image_tag`. Teardown: `make destroy` (root), then destroy the bootstrap configuration, after which the versioned bucket is emptied and deleted.

## Open Questions

- Should `/health` return 503 when `db` or `secret` is `error`? The current choice is 200 always, following the exercise's body-only contract.
- B4: is a fixed egress IP needed for the provider? If so, add Cloud NAT with a reserved address.
