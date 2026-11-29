## Why

Meridian Payments wants proof that a containerised API can run on GCP against a database that is never reachable from the internet, with secrets read at runtime and no long-lived credentials anywhere. This change delivers the Commit "Google Cloud Architect" exercise: everything built with Terraform, inside a 5-hour hard stop, following the decisions already recorded in `ASSUMPTIONS.md`.

## What Changes

- Bootstrap a private, versioned GCS bucket for Terraform remote state, using local state first and then migrating it to the bucket (C5).
- Build a Terraform root made of modules: project APIs, a dedicated VPC with private services access (A1, C2), a private-only single-zone Cloud SQL for PostgreSQL (A3, B3), two Secret Manager secrets (C3), Artifact Registry, and Cloud Run with Direct VPC egress limited to private ranges (C1, B4).
- Add a containerised Node.js HTTP API whose only route is public `GET /health`. It returns exactly `{"candidate","commit","region","db","secret"}`:
  - `db` is `ok` only if `SELECT 1` succeeded on that request.
  - `secret` is `ok` only if a Secret Manager read succeeded on that request.
  - `commit` is the image tag's short SHA and `region` comes from the Terraform variable (C6, C7).
- The app runs as its own service account, which has `secretAccessor` on the two secrets only (C3).
- **Deviation from C4 (approved):** the DB password and the placeholder API token come from ephemeral `random_password` resources. They are passed to Cloud SQL and Secret Manager through write-only arguments (`password_wo`, `secret_data_wo`), so neither value is ever written to Terraform state. This removes the conflict between C4 (state limited to the deployer) and A2/C9 (CI has to read state to plan).
- Bonus: Workload Identity Federation limited to the numeric repository ID, a read-oriented CI service account, and a GitHub Actions workflow that runs `terraform plan` on pull requests and never applies (A2, C9).
- README: deployment steps, the reasoning behind the compute choice, the controls the PoC leaves out for production (B2, B3), the C4 deviation, and teardown (C10).

## Capabilities

### New Capabilities
- `health-endpoint`: what `GET /health` returns: response shape, per-request DB and secret checks, and config values that come from the environment.
- `platform-infrastructure`: remote state, network, private Cloud SQL, Artifact Registry and Cloud Run, all expressed as Terraform modules.
- `secret-handling`: the two secrets, the write-only path that keeps them out of state, and least-privilege runtime access.
- `ci-plan`: keyless GitHub Actions authentication and a pipeline that only plans.

### Modified Capabilities
<!-- None: openspec/specs/ is empty. -->

## Impact

- New: `app/`, `terraform/bootstrap/`, `terraform/modules/*`, `terraform/envs/poc/`, `.github/workflows/terraform-plan.yml`, `Makefile`, `README.md`, `.gitignore`.
- Toolchain: Terraform ≥ 1.11 (local 1.17.2), `hashicorp/google` provider recent enough for `password_wo`/`secret_data_wo`, `hashicorp/random` ≥ 3.7 (ephemeral resources), Node.js 22 LTS image, gcloud for the image build.
- GCP: one standalone project in `europe-west1` (a variable), plus one Cloud SQL instance that bills continuously until teardown.
- `ASSUMPTIONS.md` is not edited. The C4 deviation is explained in the README, following that file's own rule.
