# Meridian Payments: GCP proof of concept

A containerised Node.js API on Cloud Run that reaches a private-only Cloud SQL for PostgreSQL database and Secret Manager. Everything is built with Terraform, and there are no long-lived credentials anywhere. Its only route, `GET /health`, proves on every request that both dependencies work.

Decisions taken before any design are in [ASSUMPTIONS.md](ASSUMPTIONS.md), and the questions sent to Meridian are in [CLARIFICATIONS.md](CLARIFICATIONS.md). This README explains what was built, how to run it, and where the build deviates from those assumptions.

## Result

Live URL: https://meridian-poc-health-yd3azlduma-ew.a.run.app/health

Response returned by `make smoke TAG=ec3fb55`, run against the deployed service (image tag `ec3fb55`, region `europe-west1`):

```
$ make smoke TAG=ec3fb55
{"candidate":"Gustavo Nogueira","commit":"ec3fb55","region":"europe-west1","db":"ok","secret":"ok"}
SMOKE OK
```

The smoke check asserts exactly these five keys in this order, `db` and `secret` equal to `ok`, `commit` equal to the tag, and `region` equal to the Terraform `region` output.

## Architecture

```
                        Internet
                           │  HTTPS (allUsers → run.invoker, C7)
                           ▼
              ┌────────────────────────────┐         Secret Manager (europe-west1 replicas)
              │ Cloud Run v2: health       │ ──────► meridian-poc-db-password
              │ SA: meridian-poc-app       │  API    meridian-poc-third-party-api-token
              │ min 1 / max 2              │         (secretAccessor on these 2 only)
              └─────────────┬──────────────┘
                            │ Direct VPC egress, PRIVATE_RANGES_ONLY
   ┌────────────────────────┼─────────────────────────────────────────┐
   │ VPC meridian-poc-vpc   ▼  (custom mode, not the default VPC)     │
   │   subnet 10.10.0.0/24 (europe-west1, Private Google Access)      │
   │                        │ private services access peering (/20)   │
   │                        ▼                                         │
   │   Cloud SQL PostgreSQL 16 · ENTERPRISE · db-f1-micro · ZONAL     │
   │   private IP only · no authorised networks · ENCRYPTED_ONLY      │
   └──────────────────────────────────────────────────────────────────┘

   GitHub Actions ──OIDC──► Workload Identity Federation (repository_id condition)
                            └─► meridian-poc-ci SA (read-only) ──► terraform plan
   Terraform state ──► gs://<project>-tfstate (versioned, PAP enforced, uniform access)
```

## Repository layout

| Path | What |
|---|---|
| `app/` | Express API (`src/`), unit tests (`test/`), Dockerfile |
| `terraform/bootstrap/` | State bucket, local state (C5) |
| `terraform/modules/project-services` | API enablement |
| `terraform/modules/network` | VPC, subnet, private services access |
| `terraform/modules/database` | Cloud SQL instance, database, user (`password_wo`) |
| `terraform/modules/secrets` | Two secrets, write-only versions, per-secret IAM |
| `terraform/modules/artifact-registry` | Docker repository, dedicated build SA, build staging bucket |
| `terraform/modules/cloud-run` | Cloud Run service, public invoker |
| `terraform/modules/github-wif` | WIF pool/provider, read-only CI service account |
| `terraform/envs/poc/` | Root: GCS backend, ephemeral secrets, app SA, wiring |
| `.github/workflows/terraform-plan.yml` | Plan-only CI on pull requests |
| `Makefile` | Deploy sequence |
| `openspec/changes/meridian-poc/` | Proposal, design, specs and task list this was built from |

## How `/health` is computed

| Field | Source |
|---|---|
| `candidate` | Terraform variable `candidate_name`, passed to the service as `CANDIDATE_NAME` |
| `commit` | Short git SHA. It is the image tag and is passed as `COMMIT_SHA`, so it always names the running image |
| `region` | Terraform variable `region`, passed as `REGION` |
| `secret` | `ok` only if **both** secrets were read through the Secret Manager API **during this request**, under the app's own service account |
| `db` | `ok` only if `SELECT 1` returned from Cloud SQL **during this request** |

Details:
- Both fields start as `error` and change only after their call succeeds. There is no default `ok` and no cached result.
- Each call has a 3 s timeout, which covers a cold start. The response is always HTTP 200, with exactly these five keys in this order.
- The DB password is read from Secret Manager on every request. New connections use the latest value read.
- The connection pool is capped at 2 per instance, and at most 2 instances run. That protects `db-f1-micro` from traffic on the public URL.
- Any other path or method returns 404.

## Deploy

Prerequisites:
- `gcloud`, logged in with `gcloud auth login` and `gcloud auth application-default login`.
- Terraform ≥ 1.11, `jq`, and a project with billing enabled.

Nothing is created in the console, and no key file is used: the deployer's own user credentials run every apply.

```bash
cp terraform/envs/poc/terraform.tfvars.example terraform/envs/poc/terraform.tfvars   # fill in
make bootstrap   # state bucket (local state)
make init        # root against gs://<project>-tfstate
make base        # APIs + Artifact Registry
git push         # make image refuses a dirty tree: the tag must name committed code
make image       # Cloud Build → <region>-docker.pkg.dev/<project>/meridian-poc/health:<sha>
make deploy      # everything else, running that image
make smoke       # asserts the five keys, db/secret = ok, commit = HEAD, region
```

- **If Cloud Build doesn't work:** if `make image` is still failing after 10 minutes, use `make image-docker`. It runs the same clean-tree check and uses the same tag, but builds with local Docker.
- **Rotation:** increase `secret_version`. One apply writes a new DB password to Cloud SQL and to Secret Manager.

**CI setup (bonus).** After `make deploy`, set these repository *variables* (not secrets: none of them is a credential) from the Terraform outputs:
- `GCP_WIF_PROVIDER` (`workload_identity_provider`) and `GCP_CI_SA` (`ci_service_account`)
- `GCP_PROJECT_ID`, `TF_STATE_BUCKET` and `CANDIDATE_NAME`

## Teardown (C10)

```bash
make destroy             # root stack
make destroy-bootstrap   # then the state bucket (empties its versions)
gcloud storage rm -r gs://<project>_cloudbuild   # left by the first, failed Cloud Build attempt (not Terraform-managed)
```

## Design choices

**Compute: Cloud Run (C1).** The workload is one stateless HTTP endpoint.
- **GKE Autopilot:** would add a cluster to secure, upgrade and pay for. Its strengths (sidecars, long-running workers, mesh) aren't needed here.
- **Compute Engine:** would add OS patching, instance groups and load balancer setup.
- **What Cloud Run gives:** HTTPS, scaling, revisions and per-service identity, with no infrastructure to run.

For a payments production platform with many services, GKE could become the right answer; that depends on the service count and platform team.

**VPC access: Direct VPC egress, not a Serverless VPC Access connector.** Google recommends Direct VPC egress. It has no connector VMs to size or pay for, and it attaches the Cloud Run instances straight to the subnet. Egress is `PRIVATE_RANGES_ONLY`: only Cloud SQL traffic enters the VPC, and Google APIs and the internet are reached directly (B4).

**Private IP mechanism: private services access (C2).** It's the simplest to express in Terraform. Private Service Connect is Google's recommendation for new designs and is what I would use in production.

**How "reachable only by the app" is enforced.**
- **Network:** the instance has no public IP and no authorised networks. Its private IP is reachable only from inside the dedicated VPC, and the only compute in that VPC is this Cloud Run service.
- **Credentials:** a client also needs the DB password. It exists only in Cloud SQL and Secret Manager, and only the app's service account (plus project owners) can read it.

This is network placement plus control over who holds the password. It is not per-workload firewalling. The production step is IAM database authentication through the Cloud SQL connector, so that no password exists at all.

## Deviations from ASSUMPTIONS.md

ASSUMPTIONS.md is not rewritten. Deviations are recorded here, following that file's own rule.

1. **C4: secrets are kept out of Terraform state.**
   - **The conflict:** C4 said the generated DB password would live in state, with the bucket restricted to the deployer. A2/C9, however, have CI run `terraform plan`, which needs to read state. So the CI identity would have been able to read the password. Refreshing a normal secret version also reads its payload.
   - **What was done instead (with approval):** the DB password and the placeholder API token come from ephemeral `random_password` resources. They are passed only through write-only arguments: `password_wo` on the Cloud SQL user and `secret_data_wo` on the secret versions.
   - **Verified in a spike before building anything else** (google provider 7.46.2, Terraform 1.17):
     - The 24-character secret value appeared 0 times in the state file.
     - An identity with only `roles/viewer` was refused `secretmanager.versions.access`.
     - Planning as that identity still refreshed the secret version with `No changes`.
   - **Result:** the CI service account reads state but can't read any secret.
2. **Database and secrets must be applied together.** An ephemeral value is regenerated on every run, so the Cloud SQL user and the `db-password` secret must receive it in the same apply. The first deployment therefore created network, database and secrets in one targeted apply. If they ever diverge, increasing `secret_version` resets both.
3. **Image builds use a dedicated service account.** This wasn't in the plan: the first `make image` failed because Cloud Build ran as the Compute Engine default SA, which couldn't read the uploaded source. Rather than widen that default identity, Terraform now creates `meridian-poc-build`. It has only `logging.logWriter`, `artifactregistry.writer` on the repository, and read access to a Terraform-managed staging bucket. The failed attempt had already auto-created a `<project>_cloudbuild` bucket. It's not managed by Terraform and is removed manually at teardown (`gcloud storage rm -r gs://<project>_cloudbuild`).
<!-- DEVIATIONS: add any further deviation found during deployment -->

## Not in the PoC: production recommendations

Left out to keep the PoC simple, cheap and inside the time budget. Most of the exact settings depend on the RPO/RTO and compliance scope Meridian hasn't confirmed yet (B2, B3).

| Area | PoC | Production |
|---|---|---|
| Database availability | Single zone, no replica | Regional HA, a read replica, PITR backups, a tested restore |
| Private connectivity | Private services access | Private Service Connect |
| DB authentication | Password over TLS, server cert not verified | Cloud SQL connector with IAM DB auth (no password) |
| Encryption keys | Google-managed | CMEK in Cloud KMS, with rotation |
| Perimeter | None | VPC Service Controls around SQL, Secret Manager, Artifact Registry |
| Logging | Default | Data Access audit logs, a log sink to a locked bucket, alerting |
| Egress | Direct from Cloud Run | Cloud NAT with a reserved IP, if the third party needs an allowlist (B4) |
| Secrets | Generated by Terraform (kept out of state) | Generated and rotated outside Terraform; the real API token set out of band |
| Organisation | Standalone project | Organisation, folders, per-environment projects, org policies (e.g. disable SA key creation) (B5) |
| CI identity | `roles/viewer` + `iam.securityReviewer` | Custom least-privilege role; apply from a protected pipeline |
| Developer DB access | None | IAP tunnel to a bastion with no public IP, running the Cloud SQL Auth Proxy (A3); migrations from the pipeline |
| Cloud Run | `allUsers`, min 1 | External load balancer with Cloud Armor; min instances sized to the SLO |
| Compliance | Nothing claimed | PCI DSS scoping; the controls above are the main gaps (B2) |

## Cost

While deployed, the main costs are:
- Cloud SQL `db-f1-micro`, which bills continuously.
- One warm Cloud Run instance (`min_instance_count = 1`, CPU only during requests), roughly US$7–10/month at idle.

Artifact Registry, Secret Manager and the state bucket cost cents. Everything is destroyed after the review. If the stack must stay up longer, set `min_instances = 0`.

## Open questions for Meridian

- Should `/health` return 503 when `db` or `secret` is `error`? It currently always returns 200, because the exercise defines the contract through the body.
- Does the third-party provider require a fixed outbound IP (B4)?
- The remaining questions in CLARIFICATIONS.md (compliance scope, RPO/RTO, organisation) still apply.
