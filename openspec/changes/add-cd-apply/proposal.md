## Why

Every deploy today is a manual `make image deploy smoke` run from a laptop, under the deployer's own user credentials. A push to `main` should deploy itself, but only after a human has seen the exact plan that will be applied, and without long-lived keys.

## What Changes

- New service account `meridian-poc-gha-apply`, defined in `terraform/envs/poc`, that GitHub Actions can impersonate only from `refs/heads/main` of this repository ID (same `repository_id_ref` pattern as `gha-build`). It gets an explicit list of predefined roles derived from the resource types in `terraform/modules/*`. No `roles/owner` or `roles/editor`. The deployer applies it once by hand.
- New workflow `.github/workflows/terraform-apply.yml` (push to `main` on `terraform/**` or `app/**`, plus `workflow_dispatch`, with one concurrency group):
  1. **image**: calls `build-image.yml` as a reusable workflow, so the image is tagged `${GITHUB_SHA::7}`.
  2. **plan**: `terraform plan -lock=false -out=tfplan` with the existing read-only CI identity. Uploads `tfplan` and prints it in the job summary.
  3. **apply** (`environment: production`, required reviewer): downloads that exact `tfplan`, runs `terraform apply tfplan` with the apply SA, then `make smoke TAG=<sha7>`.
- `build-image.yml` gains `workflow_call` and loses its own `push` trigger, so an `app/**` push builds the image once, not twice.
- Both workflows are pinned to the same Terraform version (`1.17.2`, the version that wrote the current state).
- `github-wif` module: new output `pool_name`, so the root can write the apply SA's WIF binding.
- README: CD section, manual GitHub setup, and the residual risk of the apply SA.

## Capabilities

### New Capabilities
- `cd-apply`: gated, keyless `terraform apply` of a reviewed saved plan on pushes to `main`, followed by the smoke check.

### Modified Capabilities
- None at spec level. The `ci-plan` requirements (PR plan, read-only identity) are unchanged. The read-only identity is reused, not widened.

## Impact

- **Terraform:** new `terraform/envs/poc/gha-apply.tf`, one new output in `modules/github-wif`, one new root output `gha_apply_service_account`.
- **Workflows:** new `terraform-apply.yml`; `build-image.yml` changes its triggers; `terraform-plan.yml` gets a Terraform version bump.
- **GitHub (manual):** repository variables, the `production` environment and its reviewer.
- **Security:** the apply SA can change project IAM. That makes it effectively project-owner-equivalent, and the environment gate is the main control (see design, Risks).
- **Not touched:** `CLARIFICATIONS.md`, `ASSUMPTIONS.md`, `AI-LOG.md`, the app, the Makefile.
