## ADDED Requirements

### Requirement: Keyless authentication restricted to the repository
The `github-wif` module SHALL create a Workload Identity pool and GitHub OIDC provider whose attribute condition matches the numeric repository ID, and only principals with that repository ID SHALL be able to impersonate the CI service account.

#### Scenario: Same repository
- **WHEN** a workflow in the configured repository requests credentials
- **THEN** it receives short-lived credentials for the CI SA

#### Scenario: Other or recreated repository
- **WHEN** a workflow from a different repository ID requests credentials, even with the same owner/name
- **THEN** the exchange is rejected

### Requirement: Read-only CI identity
The CI service account SHALL hold only read roles on the project and object read on the state bucket, and MUST NOT be able to modify resources or read secret payloads.

#### Scenario: Plan without secret access
- **WHEN** CI runs `terraform plan`
- **THEN** it completes without any `secretmanager.versions.access` permission

#### Scenario: Apply denied
- **WHEN** an apply is attempted with CI credentials
- **THEN** GCP returns permission denied

### Requirement: Plan on pull requests only
The workflow SHALL trigger on `pull_request` for `terraform/**`, run `fmt -check`, `init`, `validate` and `plan`, contain no `apply` step, and use no stored key.

#### Scenario: PR with Terraform change
- **WHEN** a pull request modifies Terraform
- **THEN** the workflow authenticates via WIF and publishes the plan in the job summary
