## ADDED Requirements

### Requirement: Apply identity restricted to main of this repository
Terraform SHALL define the service account `meridian-poc-gha-apply`. Its only `roles/iam.workloadIdentityUser` binding SHALL be the principalSet `attribute.repository_id_ref/<repository_id>:refs/heads/main`. It MUST NOT hold `roles/owner` or `roles/editor`.

#### Scenario: Workflow on main
- **WHEN** a workflow running on `refs/heads/main` of the configured repository ID requests credentials for the apply SA
- **THEN** the token exchange succeeds

#### Scenario: Pull request or other branch
- **WHEN** a workflow on any other ref, or from another repository ID, requests credentials for the apply SA
- **THEN** impersonation is denied

### Requirement: Image tag equals the deployed commit
The workflow SHALL build and push the image tagged with the first 7 characters of the commit SHA, and SHALL fail if that tag differs from `git rev-parse --short=7 HEAD`.

#### Scenario: Tag check
- **WHEN** the image job runs for commit `<sha>`
- **THEN** the pushed tag is `${sha::7}` and equals `git rev-parse --short=7 HEAD`, or the job fails before pushing

### Requirement: Reviewed plan is the applied plan
The plan job SHALL save the plan with the read-only CI identity and publish it in the job summary. The apply job SHALL apply that saved plan file and no other. If the state changed after the plan was saved, the apply SHALL fail instead of re-planning.

#### Scenario: Approved apply
- **WHEN** a reviewer approves the `production` deployment
- **THEN** the apply job runs `terraform apply tfplan` on the artifact produced by the plan job of the same run

#### Scenario: Stale plan
- **WHEN** the state was modified between plan and apply
- **THEN** `terraform apply tfplan` fails and nothing is changed

### Requirement: Human gate before apply
The apply job SHALL use the GitHub Environment `production`, which requires a reviewer and allows deployments from `main` only.

#### Scenario: Waiting for approval
- **WHEN** the plan job has finished
- **THEN** the apply job does not start until a required reviewer approves

### Requirement: Applies never overlap
All runs of the workflow SHALL share one concurrency group with `cancel-in-progress: false`.

#### Scenario: Second push during a pending approval
- **WHEN** a new push arrives while a run is in progress
- **THEN** the new run waits; it does not run in parallel and does not cancel the running one

### Requirement: Smoke check after apply
After a successful apply, the apply job SHALL run the same checks as `make smoke` against the `health_url` output, with the expected commit set to the deployed tag. If they fail, the job SHALL fail.

#### Scenario: Smoke passes
- **WHEN** `/health` returns the five keys in order, `db` and `secret` equal `ok`, and `commit` and `region` match
- **THEN** the job prints `SMOKE OK` and succeeds

### Requirement: No stored credentials
All inputs SHALL come from GitHub repository variables or the run context. The workflows MUST NOT use GitHub secrets or service account keys.

#### Scenario: Configuration review
- **WHEN** the workflow files are inspected
- **THEN** they reference only `vars.*`, `github.*` and OIDC through `id-token: write`
