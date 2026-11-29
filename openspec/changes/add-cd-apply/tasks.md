<!-- Nothing here is implemented until the design is approved. Claude never runs terraform apply; apply steps are marked (you). -->

## 1. Verify saved-plan behaviour (read-only)

- [x] 1.1 Locally with deployer credentials: `terraform plan -input=false -out=tfplan -var image_tag=ec3fb55` (the deployed tag; HEAD `7818294` is a README-only commit with no image); result: `No changes`, all 44 resources no-op
- [x] 1.2 `terraform show -json tfplan`: every `*_wo` attribute is null, ephemeral resources appear only as references; recorded in design D4; `tfplan` deleted

## 2. Terraform: apply identity

- [x] 2.1 `modules/github-wif`: add output `pool_name` (`google_iam_workload_identity_pool.github.name`)
- [x] 2.2 `terraform/envs/poc/gha-apply.tf`: SA `meridian-poc-gha-apply`, WIF binding on `attribute.repository_id_ref/<repo_id>:refs/heads/main`, the 11 roles from design D2 (`for_each`), `iam.serviceAccountUser` on the app SA only; all gated on `var.enable_github_wif`
- [x] 2.2a `terraform/envs/poc/viewers.tf`: `roles/viewer` for `group:gcp-hr@comm-it.cloud` (pending your PDF confirmation; switch to `user:` if IAM rejects the member at apply)
- [x] 2.3 Root output `gha_apply_service_account`
- [x] 2.4 `terraform fmt -check -recursive terraform`, `make validate`, and a local `terraform plan` (read-only) that shows only the new SA, bindings and output
- [x] 2.5 (you) `make deploy`, then `terraform output -raw gha_apply_service_account`

## 3. Workflows

- [x] 3.1 `build-image.yml`: add `workflow_call`, remove the `push` trigger, keep `workflow_dispatch`, move `concurrency` out, add the guard `git rev-parse --short=7 HEAD` == `${GITHUB_SHA::7}` before the build
- [x] 3.2 `terraform-plan.yml`: `terraform_version: "1.17.2"`
- [x] 3.3 `terraform-apply.yml`: triggers (paths `terraform/**`, `app/**`, `.github/workflows/terraform-apply.yml`; plus `workflow_dispatch`), Terraform `1.17.2`, workflow-level concurrency, `image` (reusable call), `plan` (CI SA, `-lock=false -out=tfplan`, `terraform show` to the job summary, upload with `retention-days: 1`), `apply` (`environment: production`, apply SA, init, download, `terraform apply -input=false tfplan`, `make smoke TAG=${GITHUB_SHA::7}`); actions pinned by SHA
- [x] 3.4 Grep both workflows: no `secrets.`, no key files; only `vars.*`, `github.*`, `id-token: write`

## 4. GitHub setup (you)

- [ ] 4.1 Repository variables `GCP_PROJECT_ID`, `TF_STATE_BUCKET`, `CANDIDATE_NAME`, `GCP_CI_SA`, `GCP_APPLY_SA` (design D6)
- [ ] 4.2 Environment `production`: you as required reviewer, prevent self-review off, deployment branches = `main`

## 5. First run and docs

- [ ] 5.1 (you) Run `terraform-apply.yml` by `workflow_dispatch`; check that the plan summary shows only the Cloud Run image/env change; approve; confirm `SMOKE OK` in the apply job log
- [ ] 5.2 Only if the saved-plan apply in 5.1 was tried and failed: report the exact error, then switch the apply job to the D4 fallback (re-plan with the apply SA, then apply)
- [ ] 5.3 README: CD section (flow, manual setup, apply SA residual risk, public plan artifact, "rotate with `make deploy` locally until rotation via saved plan is verified"; if 5.2 happened: "what is applied may differ from the plan shown"), only claims verified in 5.1

## 6. Environment claim on the apply SA (last; design D7)

- [ ] 6.1 `modules/github-wif`: add the mapping `attribute.repository_id_ref_env` (guarded with `"environment" in assertion`); `attribute_condition` unchanged
- [ ] 6.2 `gha-apply.tf`: apply SA binding member → `attribute.repository_id_ref_env/<repo_id>:refs/heads/main:production`; local `terraform plan` shows only the provider mapping and that binding changing
- [ ] 6.3 (you) `make deploy`; then dispatch `build-image.yml`, `terraform-plan.yml` and `terraform-apply.yml`; all three must authenticate
- [ ] 6.4 If 6.3 fails for build or plan: `git revert` the group-6 commit and (you) `make deploy` locally (no WIF needed); record the error in design D7
