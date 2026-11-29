## Context

- **Deploys today:** manual. `make image` then `make deploy` (deployer's user credentials), then `make smoke`. The last verified deploy is `ec3fb55` (smoke OK, 2026-11-29).
- **Existing CI identities** (module `github-wif`):
  - `meridian-poc-ci`: read-only (`roles/viewer`, `roles/iam.securityReviewer`, object read on the state bucket). Any ref of this repository ID may use it.
  - `meridian-poc-gha-build`: `artifactregistry.writer` on one repository. Only `refs/heads/main` may use it (`attribute.repository_id_ref`).
- **Workflows:** `build-image.yml` runs on push to `main` for `app/**` and has run green once. `terraform-plan.yml` has **never run**: the repository variables it needs (`GCP_PROJECT_ID`, `GCP_CI_SA`, `TF_STATE_BUCKET`, `CANDIDATE_NAME`) are not set yet.
- **Secrets:** come from `ephemeral "random_password"` and reach Cloud SQL / Secret Manager only through write-only arguments (`password_wo`, `secret_data_wo`) with `*_wo_version = var.secret_version`.
- **Local `terraform.tfvars`:** sets only `project_id`, `region`, `candidate_name`, `github_repository_id` and `state_bucket`. All five come from variables or the run context in CI, and everything else uses defaults. So a CI plan should match a local plan.
- **Version mismatch:** state was written by Terraform `1.17.2`. CI pins `1.11.4`.
- **Repository visibility:** public. That matters for the plan artifact (D5).

## Goals / Non-Goals

**Goals:** a push to `main` produces one reviewed plan. A human approves it, that exact plan is applied, and the smoke check runs. No keys and no secrets. Each file is small enough to explain line by line.

**Non-Goals:**
- Multiple environments.
- Applying on PRs.
- Drift detection.
- Custom IAM roles.
- Moving the bootstrap stack into CD.
- Auto-rollback: a failed smoke fails the run, and rollback is a revert commit.

## Decisions

### D1. Apply SA in `envs/poc`, WIF binding on `repository_id_ref` = main
New file `terraform/envs/poc/gha-apply.tf` containing:
- `google_service_account "gha_apply"` (`meridian-poc-gha-apply`).
- `google_service_account_iam_member` binding `roles/iam.workloadIdentityUser` to `principalSet://iam.googleapis.com/<pool>/attribute.repository_id_ref/<repo_id>:refs/heads/main`. This is the same expression as `build_wif`. The pool name comes from a new `github-wif` output `pool_name`.
- `google_project_iam_member` with `for_each` over the role list in D2.
- `google_service_account_iam_member` `roles/iam.serviceAccountUser` on the **app SA only**, so the apply SA can deploy Cloud Run as it.
- Everything gated by `count`/`for_each` on `var.enable_github_wif`, like the module.

The apply SA does not manage itself on the first run: you apply this file once with your own credentials (`make deploy`). After that it is in state like any other resource.

**Alternative considered:** put it inside `modules/github-wif`. Rejected because you asked for `envs/poc`, and because the app SA it needs `actAs` on lives in the root.

### D2. Minimum predefined roles, derived from resource types
The list comes from every `resource` in `terraform/modules/*` and `terraform/envs/poc`, checked with `grep -hoE '^resource "[a-z_0-9]+"'`. "Refresh" means Terraform also needs read on everything it manages, and each admin role below includes that.

| Role (project level unless noted) | Needed by |
|---|---|
| `roles/serviceusage.serviceUsageAdmin` | `google_project_service` |
| `roles/compute.networkAdmin` | `google_compute_network`, `google_compute_subnetwork`, `google_compute_global_address`, `google_service_networking_connection` (includes `servicenetworking.services.addPeering`, `.get`, `.deleteConnection`); `compute.subnetworks.use` for Cloud Run Direct VPC egress |
| `roles/cloudsql.admin` | `google_sql_database_instance`, `google_sql_database`, `google_sql_user` |
| `roles/secretmanager.admin` | `google_secret_manager_secret`, `_secret_version` (add version), `_secret_iam_member` (setIamPolicy) |
| `roles/artifactregistry.admin` | `google_artifact_registry_repository`, `_repository_iam_member` |
| `roles/run.admin` | `google_cloud_run_v2_service`, `_service_iam_member` (`allUsers` invoker) |
| `roles/iam.serviceAccountAdmin` | `google_service_account` (×4), `google_service_account_iam_member` (×2, and ×2 more from D1) |
| `roles/iam.serviceAccountUser`, **on the app SA only** | Cloud Run `template.service_account` (actAs) |
| `roles/resourcemanager.projectIamAdmin` | `google_project_iam_member` (×3, and the D1 bindings) |
| `roles/iam.workloadIdentityPoolAdmin` | `google_iam_workload_identity_pool`, `_pool_provider` |
| `roles/storage.admin` | `google_storage_bucket` (build staging), `google_storage_bucket_iam_member` (staging and **state** bucket), and state read/write plus the lock object in the state bucket |

Eleven bindings, no basic roles. `roles/servicenetworking.networksAdmin` was in the first draft and is **dropped**. Every permission the PSA connection uses is already in `compute.networkAdmin` (checked with `gcloud iam roles describe`, 2026-11-29). Its extra permissions (DNS zones, `addSubnetwork`, consumer config) are not used by any resource here. Over-broad but justified: `secretmanager.admin` includes `secretmanager.versions.access`, so the apply SA can read secret payloads. Narrower options I did **not** take, to keep the change small:
- `secretmanager.secretVersionAdder` plus a custom role for secret IAM.
- Bucket-scoped storage roles. Creating the staging bucket needs `storage.buckets.create` at project level.

**Not verified:** that this set is sufficient. The only real test is an apply, which I don't run. Two runs will show it:
1. Your manual one.
2. The first CD run with real changes. A no-op run only proves refresh (read) permissions, not write permissions.

A `403` there names the missing permission.

### D3. Workflow shape: three jobs, one concurrency group
```
on: push (main, paths terraform/**, app/**) + workflow_dispatch
concurrency: { group: terraform-apply, cancel-in-progress: false }
permissions: { contents: read, id-token: write }

image  → uses: ./.github/workflows/build-image.yml   (build SA, tag ${GITHUB_SHA::7})
plan   → needs: image   (CI SA)    init → plan -lock=false -out=tfplan → summary → upload-artifact
apply  → needs: plan, environment: production (apply SA)
         init → download-artifact → apply tfplan → make smoke TAG=${GITHUB_SHA::7}
```
- **Image always builds:** the image tag is the commit SHA and `COMMIT_SHA` must name the running image. So a push that changes only `terraform/**` still needs an image for its SHA, and the image job runs every time.
- **Reuse `build-image.yml`:** add `workflow_call`, remove its `push` trigger (otherwise `app/**` pushes build twice), and keep `workflow_dispatch`. Add a guard step before `docker build`: `test "$(git rev-parse --short=7 HEAD)" = "${GITHUB_SHA::7}"`. It fails in the rare case where 7 characters are ambiguous and git would print 8. Move its top-level `concurrency` into the caller: the caller's group already serialises runs.
- **Same Terraform in both jobs:** both use `hashicorp/setup-terraform` with `terraform_version: 1.17.2` and `terraform_wrapper: false`, and run `terraform init` with the committed `.terraform.lock.hcl`. A saved plan must be applied by the same Terraform version with the same providers. `terraform-plan.yml` gets the same version bump.
- **Smoke reuses the Makefile:** `make smoke TAG=<sha7>` from the repo root. The init'd `terraform/envs/poc` gives `health_url` and `region`. `make`, `curl` and `jq` are on `ubuntu-latest`. Running the Makefile target means no smoke logic is duplicated. The Makefile's `PROJECT_ID ?= $(shell gcloud …)` is evaluated but unused by `smoke`.
- **Inputs:** `TF_VAR_*` exactly as in `terraform-plan.yml`, plus `TF_VAR_image_tag=${GITHUB_SHA::7}`. `-var` is not allowed with a saved plan (see D4), so all variables are fixed at plan time.

### D4. Saved plans: what the docs say and what is still unverified
Sources were read on 2026-11-29 and are the current v1.17 docs.

| Question | What the docs say | Status |
|---|---|---|
| Are ephemeral values in the plan file? | "Terraform does not store information about ephemeral resources in state or plan files." ([ephemeral resources](https://developer.hashicorp.com/terraform/language/resources/ephemeral)) | Documented: no |
| Are write-only values in the plan file? | "Terraform does not store them in state or plan files." ([ephemeral / write-only](https://developer.hashicorp.com/terraform/language/manage-sensitive-data/ephemeral)); "it sends write-only arguments to the provider during every operation." ([write-only](https://developer.hashicorp.com/terraform/language/manage-sensitive-data/write-only)) | Documented: no |
| Does `apply tfplan` re-open ephemeral resources and supply write-only values? | Not stated on any of those pages, or on the [plan](https://developer.hashicorp.com/terraform/cli/commands/plan) / [apply](https://developer.hashicorp.com/terraform/cli/commands/apply) pages | **Unverified** |
| Can a saved plan be used with ephemeral resources or write-only arguments at all? | No limitation documented, and no support statement either | **Unverified** |
| Can `-var` be passed at apply? | "Only available when you run `terraform apply` without a saved plan file." ([apply](https://developer.hashicorp.com/terraform/cli/commands/apply)) | Documented: no |
| Is the plan file sensitive? | Sensitive values are "saved in cleartext in the plan file … treat any saved plan files as potentially-sensitive artifacts." ([plan, `-out`](https://developer.hashicorp.com/terraform/cli/commands/plan)) | Documented: yes |
| What does `-lock=false` on plan mean? | "Don't hold a state lock during the operation. This is dangerous if others might concurrently run commands…" ([plan](https://developer.hashicorp.com/terraform/cli/commands/plan)); "we do not recommend it" ([locking](https://developer.hashicorp.com/terraform/language/state/locking)) | Documented |
| Does `apply tfplan` take the lock, and does it reject a plan made against older state? | Locking page: Terraform locks "for all operations that could write state". It is not stated explicitly for saved plans, and stale-plan rejection is not stated on these pages | **Unverified** |

**What this means here:**
- **Normal pushes:** `secret_version` is unchanged, so the write-only resources show no change and the plan only updates Cloud Run (and its env). Whether ephemeral resources are re-opened at apply doesn't matter for those runs.
- **Rotation is the risk:** if `secret_version` is bumped, a value must be generated at apply time and sent to both Cloud SQL and Secret Manager in the same run. If the saved-plan apply doesn't do that, the result could be an error, or (worst case) a password mismatch. That mismatch would be visible right away as `db: error` in smoke.
- **`-lock=false` itself is not the problem:** only the read-only CI SA plans, and nothing else writes state except the apply job (same concurrency group) or you, locally.

**Verification before relying on it (task group 1, no apply by me):**
1. Make a saved plan locally with your credentials: `terraform plan -out=tfplan`, read-only. Check that `terraform show -json tfplan` contains no secret value and that the secret versions are a no-op.
2. Run the first CD run without a rotation. It should apply only the image change and pass smoke. This also exercises stale detection and locking in practice.
3. Rotation through a saved plan stays **unverified** until you choose to test it. Until then, the README says: *rotate with `make deploy` locally, not through CD.*

**Step 1 result (2026-11-29, Terraform 1.17.2, deployer credentials, `image_tag=ec3fb55`):**
- `terraform plan -out` opened and closed both ephemeral `random_password` resources and reported `No changes`: 44 resources, all `no-op`.
- In `terraform show -json`, every `*_wo` attribute (`password_wo`, `secret_data_wo`, `root_password_wo`) is `null` in `planned_values`, `prior_state` and `resource_changes`, with zero non-null values.
- The ephemeral resources appear only as reference names (`depends_on`, `expressions.references`), never as values.
- What this does **not** show: how `apply tfplan` behaves.

**Fallback if step 2 fails (the simplest honest alternative, approved, used only after the saved-plan apply has been tried and failed):** the apply job re-plans with the apply SA and applies that new plan (`terraform apply -auto-approve`, holding the lock), after the environment approval. The reviewer approves the plan job's output as a *preview*. The README would then state plainly: **what is applied may differ from the plan shown.** I would not hide this behind a diff-comparison script, which you would then have to defend in the review.

### D5. Plan artifact
- `actions/upload-artifact` / `download-artifact`, pinned by SHA like the existing actions, with `retention-days: 1`.
- **What is in it:** the plan file contains the full configuration and the input variables (project ID, candidate name, repository ID). None of these is a credential. Under D4's documented behaviour it contains no secret value.
- **Who can read it:** the repository is **public**, so treat the artifact as public. That is acceptable only because of the ephemeral/write-only design. If a real secret were ever passed as a normal variable, this would leak it, so the README must say so.

### D6. Manual GitHub setup (you)
**Repository variables:**

| Variable | Status | Value |
|---|---|---|
| `GCP_WIF_PROVIDER`, `GCP_BUILD_SA`, `GAR_REPOSITORY`, `GCP_REGION` | already set | |
| `GCP_PROJECT_ID` | **missing** | project ID |
| `TF_STATE_BUCKET` | **missing** | state bucket name |
| `CANDIDATE_NAME` | **missing** | must match local `candidate_name` exactly, or the first plan will change Cloud Run env |
| `GCP_CI_SA` | **missing** | `terraform output -raw ci_service_account` |
| `GCP_APPLY_SA` | **new** | `terraform output -raw gha_apply_service_account` after your manual apply |

**Environment `production`:**
- Required reviewers: you.
- **Prevent self-review: off** (you are the only reviewer).
- Deployment branches and tags: *Selected branches*, `main`.
- No wait timer.
- No environment secrets or variables.

**Optional:** branch protection on `main`. As the only maintainer you can push straight to `main` anyway, so the environment approval is the real gate.

## Risks / Trade-offs

- **[The apply SA is owner-equivalent]**
  - Why: `projectIamAdmin` lets it grant itself `roles/owner`. `serviceAccountAdmin` lets it grant itself `serviceAccountTokenCreator` on any SA. `workloadIdentityPoolAdmin` lets it change the provider's `attribute_condition` so other repositories are trusted.
  - Root cause: the Terraform it applies manages IAM and WIF, so any identity that can apply that config can escalate. Dropping `roles/editor` limits accidents, not a determined attacker.
  - Mitigations: the binding is `main` only, every apply needs a `production` approval, and no key exists.
  - Optional hardening, not in this change: an IAM Condition on `projectIamAdmin` limiting grantable roles with `api.getAttribute('iam.googleapis.com/modifiedGrantsByRole', []).hasOnly([...])`.
- **[Until D7 lands, any workflow on `main` can impersonate the apply SA, not only the gated job]** → D7 closes this as the last task. D7 itself risks breaking all token exchanges, and its revert plan covers that.
- **[Concurrency queue drops intermediate runs]** → GitHub keeps one *pending* run per group, and a newer pending run cancels the older one. If you push twice while a run waits for approval, the middle push is never planned, and the last one deploys the newest SHA. That is acceptable, since it deploys the newest code.
- **[Terraform 1.11.4 vs state written by 1.17.2]** → Pin 1.17.2 in both workflows. It is not verified whether 1.11.4 can read that state, and after this change it doesn't need to.
- **[`terraform-plan.yml` has never run]** → The first CD plan is also the first ever CI plan with the read-only SA. Run `workflow_dispatch` once and watch it, before relying on push triggers.
- **[Approval expiry]** → A pending deployment that nobody approves times out after 30 days (GitHub limit). Nothing is applied.
- **[Smoke failure after apply]** → The run fails, and the broken revision stays live. Roll back with a revert commit through the same pipeline, or `make deploy TAG=<good sha>` locally.

## Migration Plan

1. Merge the Terraform part. **You** run `make deploy` locally. That creates the apply SA and its roles, and is also the first test of D2.
2. Set the variables and the environment from D6.
3. Merge the workflows. Run `terraform-apply.yml` by `workflow_dispatch`, read the plan summary, approve, and watch the apply and smoke.

**Rollback:** delete `terraform-apply.yml` and restore the `push` trigger in `build-image.yml`. The apply SA can be removed by deleting `gha-apply.tf` and running a local `make deploy`.

### D7. Apply SA also requires the `production` environment (approved, last task)
**GitHub claims** (read 2026-11-29):
- `environment`: "The name of the environment used by the job." ([OIDC reference](https://docs.github.com/en/actions/reference/security/oidc))
- Example token: `"sub": "repo:octo-org/octo-repo:environment:prod"` with `"environment": "prod"`. ([OIDC concepts](https://docs.github.com/en/actions/concepts/security/openid-connect))
- Reusable workflows: "the token will include the standard claims that contain information about the calling workflow". So `ref` in the `image` job is the caller's `refs/heads/main`, and `gha-build` keeps working. ([OIDC with reusable workflows](https://docs.github.com/en/actions/how-tos/secure-your-work/security-harden-deployments/oidc-with-reusable-workflows))

**Change:**
- One extra mapping on the provider: `attribute.repository_id_ref_env = assertion.repository_id + ':' + assertion.ref + ':' + ("environment" in assertion ? assertion.environment : "none")`.
- The apply SA binding member becomes `principalSet://…/attribute.repository_id_ref_env/<repo_id>:refs/heads/main:production`. A principalSet matches one attribute, so a combined value is what makes this an AND of repository, branch and environment.
- The provider's `attribute_condition` is **unchanged**, and so are the `ci` and `gha-build` bindings.

**Unverified:** Google's docs don't say what happens when a mapping references a claim that's missing from the token ([WIF](https://docs.cloud.google.com/iam/docs/workload-identity-federation): not stated). The `plan` and `image` jobs have no environment, so a failing mapping could break **every** exchange through this provider, including plan and build. That's why the expression guards with `"environment" in assertion`. Ternaries appear in Google's own mapping examples, but the `in` test on `assertion` is standard CEL and not shown in Google's docs.

**Verification after your apply:**
1. `workflow_dispatch` `build-image.yml`.
2. `workflow_dispatch` `terraform-plan.yml`, or a PR.
3. A `terraform-apply.yml` run.

All three must authenticate.

**Revert plan if 1 or 2 fails:** `git revert` the D7 commit, and you run `make deploy` locally with your own credentials. That needs no WIF, so a broken provider can't block the revert. Both the mapping and the binding go back to the D1 form.

### D8. Paths filter
`push.paths`: `terraform/**`, `app/**`, `.github/workflows/terraform-apply.yml`. A change to `build-image.yml` alone doesn't trigger a deploy.

## Open Questions

1. `gcp-hr@comm-it.cloud`: is it a user or a group? This decides `user:` vs `group:` for a `roles/viewer` binding in `envs/poc`.
