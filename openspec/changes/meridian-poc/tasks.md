<!--
Ordered by risk: the earlier a task, the more likely it is to sink the deliverable if left late.
Times are elapsed-clock targets inside the 5h hard stop.
CUT LINES:
  - If group 4 is not green by 3:00, skip group 6 (CI bonus) entirely.
  - If group 6 is not green by 4:00, stop it, commit what exists, and note it in the README.
  - Group 8 (README) is never cut; start it no later than 4:15.
-->

## 1. Spike: write-only secrets (0:00–0:25, highest unknown)

- [x] 1.1 Scratch config in `terraform/spike/` (git-ignored, removed after): `required_version = ">= 1.11"`; pin `hashicorp/google` (`~> MAJOR.MINOR`) and `hashicorp/random` (`~> 3.7`); `ephemeral "random_password"`; `google_secret_manager_secret` + version using `secret_data_wo` / `secret_data_wo_version`; with `terraform providers schema -json | jq`, confirm that `google_sql_user` exposes `password_wo` / `password_wo_version` and `google_secret_manager_secret_version` exposes `secret_data_wo` / `secret_data_wo_version` in the pinned version
- [x] 1.1a Edition check: confirm the schema exposes `google_sql_database_instance.settings.edition` and accepts `ENTERPRISE`; write the `lifecycle.precondition` (shared-core `db-f1-*`/`db-g1-*` tier requires `ENTERPRISE`) and confirm `terraform plan` fails when the edition is changed to `ENTERPRISE_PLUS`. The API's acceptance of `db-f1-micro` + `ENTERPRISE` is proven at the first real apply (3.4), since creating an instance in the spike would cost about 10 minutes
- [x] 1.2 Apply the secret part with local state; `grep` the state file to confirm the generated value is absent
- [x] 1.3 Plan again impersonating a throwaway SA with `roles/viewer` only (no `secretAccessor`); confirm refresh of the secret version succeeds without `:access`
- [x] 1.4 Record the outcome and the exact verified google provider version in design D10, and use that constraint in every `versions.tf`; if 1.1 or 1.3 fails, switch to the D4 fallback now (C4 as written, CI gets state read + version accessor, documented gap); destroy spike and delete `terraform/spike/`

## 2. Bootstrap and project readiness (0:25–0:45)

- [x] 2.1 `.gitignore` (`*.tfstate*`, `.terraform/`, `*.tfvars` except examples, `node_modules/`, `terraform/spike/`; must **not** ignore `.terraform.lock.hcl`), and the `terraform/` + `app/` directory skeleton
- [x] 2.2 `terraform/bootstrap`: enable `storage`/`serviceusage`; state bucket (versioning, uniform access, PAP enforced, location `var.region`); output bucket name; `terraform.tfvars.example`
- [x] 2.3 Apply bootstrap with `gcloud auth application-default login` credentials; verify bucket settings with `gcloud storage buckets describe`; run `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64` and commit `terraform/bootstrap/.terraform.lock.hcl`
- [x] 2.4 `modules/project-services` (Compute, Service Networking, SQL Admin, Secret Manager, Run, Artifact Registry, Cloud Build `cloudbuild.googleapis.com`, IAM, IAM Credentials, STS, Resource Manager; `disable_on_destroy = false`) and root `envs/poc` skeleton (`backend "gcs" {}`, providers, variables with EU validation); `make init` against the bucket; run `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64` and commit `terraform/envs/poc/.terraform.lock.hcl`; apply services only and confirm `cloudbuild.googleapis.com` is enabled

## 3. Network and private database (0:45–1:15; long apply, overlap with group 4 coding)

- [x] 3.1 `modules/network`: custom VPC, subnet with Private Google Access and primary range `var.subnet_cidr` (default `10.10.0.0/24`; validation rejects anything smaller than `/26`, the Direct VPC egress minimum), `/20` `VPC_PEERING` range, service networking connection with `deletion_policy = "ABANDON"`; outputs
- [x] 3.2 Root: `ephemeral "random_password" "db"`, `"api_token"`; variable `secret_version` (default 1)
- [x] 3.3 `modules/database`: Cloud SQL `POSTGRES_16`, `edition = "ENTERPRISE"` (explicit; PG16+ defaults to Enterprise Plus, which rejects `db-f1-micro`) with the precondition from 1.1a, `ZONAL`, `var.db_tier`, `ipv4_enabled = false`, `private_network`, `ssl_mode = ENCRYPTED_ONLY`, `deletion_protection = false`, `depends_on` PSA; database; user with `password_wo` + `password_wo_version`; outputs `private_ip`, `db_name`, `db_user`
- [x] 3.4 Start `terraform apply` for network + database **+ secrets + app SA in the same apply** (design D4 same-apply rule: the ephemeral value must reach Cloud SQL and Secret Manager in one run) (≈10–15 min) and proceed to group 4 while it runs; afterwards confirm no public IP and `edition: ENTERPRISE` via `gcloud sql instances describe`

## 4. Thin vertical slice: Cloud Run → Cloud SQL + Secret Manager (1:15–3:00)

- [x] 4.1 `modules/secrets`: two secrets (user-managed replication in `var.region`), versions with `secret_data_wo` + `secret_data_wo_version`, per-secret `secretAccessor` for `var.accessor_member`; outputs secret IDs
- [x] 4.2 Root: app service account + `roles/logging.logWriter`; wire `secrets` with the app SA and the same ephemeral values used by `database`
- [x] 4.3 `modules/artifact-registry`: Docker repo in `var.region`; output repo URL; dedicated build SA + Terraform-managed staging bucket (D6, added after the first `make image` failed on the default compute SA), `app/cloudbuild.yaml`, `app/.gcloudignore`
- [x] 4.4 App: `app/package.json` (Express, `pg`, `@google-cloud/secret-manager`), `src/secrets.js`, `src/db.js` (pool max 2, `password` as a function returning the latest value read, ssl, 3 s connection/query timeouts), `src/secrets.js` calls with a 3 s timeout, `src/server.js` (`GET /health`: read both secrets in parallel on every request, then `SELECT 1`, per design D5; fixed key order, 404 otherwise, JSON logs without secret values, `PORT` default 8080)
- [ ] 4.5 `app/Dockerfile` (multi-stage `node:22-slim`, `npm ci --omit=dev`, non-root `node` user) and `.dockerignore`; `docker build` locally and `curl localhost:8080/health` → shape correct with `db`/`secret` = `error`
- [x] 4.6 `modules/cloud-run`: v2 service, app SA, image `<repo>/health:<image_tag>`, Direct VPC egress `PRIVATE_RANGES_ONLY`, env vars per D2, min 1 / max 2 (min 1 until the review is over; cost in D2), `allUsers` invoker; output URL. Root outputs `service_url`, `health_url`
- [x] 4.7 `Makefile`: `bootstrap`, `init`, `base`, `image` (first `test -z "$(git status --porcelain)"` or exit non-zero with a message; then `gcloud builds submit`, tag `git rev-parse --short HEAD`), `image-docker` (same clean-tree check; `gcloud auth configure-docker <region>-docker.pkg.dev`, `docker build`, `docker push`, same tag), `deploy`, `smoke` (`curl | jq` asserting five keys, `db`/`secret` = `ok`, `commit` = HEAD short SHA, `region`), `destroy`
- [ ] 4.8 Commit and push, then run `make base image deploy smoke` until green. If `make image` (Cloud Build) is still failing after 10 minutes, switch to `make image-docker` and note it in the README; capture the `curl` output for the README

## 5. Verify the security claims (3:00–3:15)

- [ ] 5.1 `terraform state pull` contains neither generated secret value
- [ ] 5.2 App SA has no project-level `secretmanager` role; bindings exist only on the two secrets
- [ ] 5.3 Temporarily remove the token accessor binding → `/health` returns `"secret":"error"`; restore via apply
- [ ] 5.4 Repository search: no `google_service_account_key`, no credential files, no secret literals; `git ls-files` lists both `.terraform.lock.hcl` files; `make image` refuses on a deliberately dirtied tree; `terraform fmt -check -recursive` and `validate` pass

## 6. Bonus: WIF + plan-only CI (3:15–4:00, cuttable)

- [ ] 6.1 `modules/github-wif`: pool, OIDC provider (mapping incl. `attribute.repository_id`, `attribute_condition` on numeric ID), CI SA, `workloadIdentityUser` for the repository-ID `principalSet`, `roles/viewer`, `roles/iam.securityReviewer`, `objectViewer` on the state bucket; outputs provider name and SA email; apply
- [x] 6.2 `.github/workflows/terraform-plan.yml`: `pull_request` on `terraform/**`; `permissions: id-token: write, contents: read`; `google-github-actions/auth` with repo variables; `setup-terraform`; `fmt -check -recursive`, `init -backend-config`, `validate`, `plan -lock=false -input=false`; plan to `$GITHUB_STEP_SUMMARY`; no apply step
- [ ] 6.3 Open a test PR and confirm the plan job succeeds (no secret-access errors); link the run in the README

## 7. App tests and hardening (4:00–4:15)

- [x] 7.1 `node:test` unit tests with mocked db/secrets: all ok, db error, secret error, timeout → error, exactly five keys in order, 404 on other routes; `npm test` green
- [x] 7.2 Confirm `ok` is never a default in code paths (review handler)

## 8. README and records (4:15–4:50, never cut)

- [ ] 8.1 Architecture diagram, prerequisites, deploy (`make` sequence) and teardown steps, how each `/health` field is derived, sample output
- [ ] 8.2 Compute choice: Cloud Run vs GKE Autopilot vs Compute Engine; Direct VPC egress vs connector
- [ ] 8.3 Deviation section: C4 replaced by write-only secrets, why, and spike result; any other deviation from `ASSUMPTIONS.md`
- [ ] 8.4 "Not in the PoC / production": HA + read replica, PITR and tested restore, PSC, CMEK, VPC-SC, audit logs, Cloud NAT for fixed egress, Cloud SQL connector + IAM DB auth / CA verification, custom CI role, org policies, IAP bastion path, PCI DSS gaps (B2)
- [ ] 8.5 "How 'reachable only by the app' is enforced" (network placement + credential custody) and open questions (503 vs 200, fixed egress IP)

## 9. Wrap-up (4:50–5:00)

- [ ] 9.1 Final `fmt`/`validate`/`npm test`; commit on a branch
- [ ] 9.2 Append session transcripts to `AI-LOG.md` (redact credentials)
- [ ] 9.3 Confirm `make destroy` path is documented and ready for after the review (C10); README notes that if the stack must outlive the review, `min_instance_count` goes back to 0
