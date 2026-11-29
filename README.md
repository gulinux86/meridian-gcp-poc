# Meridian Payments: GCP proof of concept

A Node.js API on Cloud Run that reaches a private-only Cloud SQL for PostgreSQL database and Secret Manager. It is built entirely with Terraform and uses no long-lived credentials. `GET /health` proves on every request that both work. Pre-build decisions: [ASSUMPTIONS.md](ASSUMPTIONS.md) (C11 and C12 were added during the build). Questions to Meridian: [CLARIFICATIONS.md](CLARIFICATIONS.md).

## Result

Live at https://meridian-poc-health-yd3azlduma-ew.a.run.app/health, running commit `b7f5e5d`. It was deployed by [CD run 46302061733](https://github.com/gulinux86/meridian-gcp-poc/actions/runs/46302061733) after manual approval. Docs-only commits don't trigger CD. Smoke output from that run:
```
{"candidate":"Gustavo Nogueira","commit":"b7f5e5d","region":"europe-west1","db":"ok","secret":"ok"}
SMOKE OK
```
**Failure proof:**
- With the app's `secretAccessor` binding on the API-token secret removed outside Terraform, `secret` was still `ok` at 16:27:51 and became `error` at 16:33:04 (IAM propagation delay). `db` stayed `ok`.
- Restoring it with `make deploy` planned exactly 1 to add, then `SMOKE OK`.
- HTTP status stays 200 when degraded, on purpose: the contract is the JSON body.

## Architecture
```
Internet ─HTTPS─► Cloud Run (app SA) ──API──► Secret Manager (accessor on 2 secrets only)
                     │ Direct VPC egress (private ranges only)
                     ▼ custom VPC ─private services access─► Cloud SQL PG16, private IP only
GitHub Actions ─OIDC─► WIF ─► plan SA (read-only) · build SA ─► Artifact Registry · apply SA
Terraform state ─► GCS bucket (versioned, public access prevention), created by a bootstrap stack
```

## Key decisions
- **Cloud Run:** one stateless endpoint needs no cluster or VMs to operate. Direct VPC egress means no connector VMs.
- **Cloud SQL `edition = "ENTERPRISE"`, explicit:** PostgreSQL 16 defaults to Enterprise Plus, which rejects `db-f1-micro`. A precondition fails the plan on a mismatch.
- **Secrets kept out of state (deviation from C4):** `ephemeral "random_password"` values go only to write-only arguments (`password_wo`, `secret_data_wo`). A spike found the value 0 times in state, and a viewer-only identity could still plan. So the plan identity reads state but can't read any secret. Ephemeral values are regenerated on every run, so the DB user and the DB-password secret must be set in the same apply.
- **Three GitHub identities, all keyless through WIF, bound to the numeric repository ID:**

| Identity | Can do | Usable from |
|---|---|---|
| `meridian-poc-ci` | plan: `viewer`, `securityReviewer`, read state | any ref of this repository |
| `meridian-poc-gha-build` | push to one Artifact Registry repository | `refs/heads/main` |
| `meridian-poc-gha-apply` | 11 predefined roles, no basic roles; **effectively owner-equivalent**, since the Terraform manages IAM | `refs/heads/main`, after approval in Environment `production` |

## How to run
Needs `gcloud` (user and application-default login), Terraform 1.17.2, `jq`, and a billed project. Fill `terraform/envs/poc/terraform.tfvars` from the `.example` file.
```bash
make bootstrap && make init && make base   # state bucket, backend, APIs + Artifact Registry
make image                                 # Cloud Build; clean tree required; TAG = git rev-parse --short=7 HEAD
make deploy                                # or make deploy TAG=<sha> for an image that already exists
make smoke TAG=<sha>
make destroy && make destroy-bootstrap     # teardown
gcloud storage rm -r gs://<project>_cloudbuild   # also delete this auto-created bucket if it exists (not managed by Terraform)
```
- **Image:** the image of this delivery was built by CI (`build-image.yml`, tag = short SHA). `make image` (Cloud Build with the dedicated build service account) is the local alternative: tried once early (it failed, which led to the dedicated build SA); not used for the delivered image.
- **CD** (`terraform-apply.yml`) runs on a push to `main` touching `terraform/**`, `app/**` or the workflow itself. It builds the image (short-SHA tag), plans with the read-only identity (`-out`, shown in the job summary), waits for approval in `production`, applies **that same saved plan** with the apply identity, then runs `make smoke`. `terraform-plan.yml` plans on pull requests.
- **Verified once:** the saved-plan apply worked with ephemeral and write-only resources and took the state lock.
- **Not tested:** stale-plan rejection; secret rotation through a saved plan (rotate with a local `make deploy`); the pull-request plan; a negative test of the main-only restriction; the `production` environment claim in the token (designed in `openspec/changes/add-cd-apply` D7, not applied).

## AI usage
- **Tools:** Claude chat (claude.ai) for planning and design review. The model selector showed Claude Sonnet 5.5 at the end of the session; earlier turns may have used another model. Claude Code v2.1.332 with Claude Opus 5.5 (`claude-opus-5-5`) and OpenSpec (propose → design → tasks → apply) for the build.
- **AI-generated code, estimate:** about 90% of Terraform, app and workflow lines were written by Claude Code. I reviewed every change and made the design calls.
- **Corrected AI proposals** (search [AI-LOG.md](AI-LOG.md), Claude Code session 2, for the quote):
  - No explicit Cloud SQL edition, so `db-f1-micro` would fail: "defaults to Enterprise Plus, which does not accept db-f1-micro".
  - Subnet too small for Direct VPC egress: "make the Cloud Run subnet /26 or larger".
  - `make image` could tag uncommitted code: "make image must fail when git status --porcelain is not empty".
  - A false rationale in design D1, caught when I asked for a review: "to avoid a module cycle".

## Time, gaps, next steps
- **Actual time spent:** TIME_SPENT_PLACEHOLDER.
- **Still open at a 5 h stop:** D7 not applied, the pull-request plan never run, and the untested cases listed under CD.
- **With more time:** Private Service Connect instead of private services access; IAM database auth through the Cloud SQL connector (no password); a custom role or IAM Conditions to limit what the apply identity can grant.
- **Production recommendations, not implemented:** Cloud Armor in front of a load balancer; Memorystore if a cache is ever needed; Cloud CDN for static content, never caching `/health`; Cloud SQL regional HA and a read replica.
