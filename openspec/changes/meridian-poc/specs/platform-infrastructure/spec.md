## ADDED Requirements

### Requirement: Terraform-only with remote state
All GCP resources SHALL be created by Terraform. A `terraform/bootstrap` configuration with local state SHALL create a GCS state bucket in `var.region` with versioning, uniform bucket-level access and public access prevention enforced; the root `terraform/envs/poc` SHALL use the `gcs` backend on that bucket. No console step is permitted.

#### Scenario: Fresh project
- **WHEN** bootstrap then root are applied to a project with billing enabled and default APIs only
- **THEN** both applies succeed with no manual console action

#### Scenario: Local state not committed
- **WHEN** the repository is inspected
- **THEN** `*.tfstate*` and `.terraform/` are git-ignored and absent

### Requirement: Modular composition
The root SHALL compose the modules `project-services`, `network`, `database`, `secrets`, `artifact-registry`, `cloud-run` (and `github-wif` if the bonus is delivered), each with `variables.tf`, `outputs.tf`, `versions.tf`, `main.tf`. Every `versions.tf` SHALL declare `required_version = ">= 1.11"` and pin `hashicorp/google` to a version range that supports `password_wo` and `secret_data_wo`. The `.terraform.lock.hcl` of `terraform/bootstrap` and `terraform/envs/poc` SHALL be committed.

#### Scenario: Static checks pass
- **WHEN** `terraform fmt -check -recursive` and `terraform validate` run
- **THEN** both succeed

#### Scenario: Old Terraform rejected
- **WHEN** `terraform init` runs with Terraform 1.10 or older
- **THEN** it fails on the `required_version` constraint

#### Scenario: Lock files committed
- **WHEN** the repository is inspected
- **THEN** `terraform/bootstrap/.terraform.lock.hcl` and `terraform/envs/poc/.terraform.lock.hcl` are tracked by git, with hashes for `linux_amd64`

### Requirement: Required APIs enabled by Terraform
The `project-services` module SHALL enable every API the stack uses, including `cloudbuild.googleapis.com`, with `disable_on_destroy = false`.

#### Scenario: Cloud Build available
- **WHEN** the root has been applied with `-target=module.project_services`
- **THEN** `gcloud services list --enabled` includes `cloudbuild.googleapis.com`

### Requirement: Images built only from committed code
The image build target SHALL refuse to run when `git status --porcelain` produces output, and SHALL tag the image with `git rev-parse --short HEAD`. A `docker build`/`docker push` fallback SHALL apply the same check and the same tag.

#### Scenario: Dirty tree
- **WHEN** `make image` (or `make image-docker`) runs with uncommitted or untracked changes
- **THEN** it exits non-zero before any build starts

#### Scenario: Clean tree
- **WHEN** the tree is clean and HEAD is `a1b2c3d`
- **THEN** the pushed image tag is `a1b2c3d`

### Requirement: EU region variable
`region` SHALL default to `europe-west1` and reject values not starting with `europe-`. No resource is created outside that region except global-only resources (VPC, PSA range, IAM).

#### Scenario: US region rejected
- **WHEN** `region = "us-central1"` is planned
- **THEN** variable validation fails

### Requirement: Dedicated VPC with private services access
The `network` module SHALL create a custom-mode VPC, one regional subnet whose primary range is `/26` or larger (Direct VPC egress requirement; default `/24`), a `VPC_PEERING` range and a service networking connection. The default VPC MUST NOT be used.

#### Scenario: Subnet too small
- **WHEN** `subnet_cidr` is set to a `/27` or smaller range
- **THEN** variable validation fails before planning

#### Scenario: Default network unused
- **WHEN** the plan is inspected
- **THEN** no resource references the `default` network

### Requirement: Private-only Cloud SQL for PostgreSQL
The `database` module SHALL create a single-zone PostgreSQL instance with private IP on the dedicated VPC, public IP disabled, no authorised networks, encrypted-only connections, deletion protection off, plus an application database and user. The edition SHALL be set explicitly to `ENTERPRISE`, because the PostgreSQL 16+ default (Enterprise Plus) does not accept shared-core tiers such as `db-f1-micro`.

#### Scenario: Shared-core tier accepted
- **WHEN** the instance is created with `db_tier = "db-f1-micro"`
- **THEN** creation succeeds and the instance reports `edition: ENTERPRISE`

#### Scenario: Incompatible combination blocked
- **WHEN** a shared-core tier is combined with any edition other than `ENTERPRISE`
- **THEN** the module's precondition fails the plan

#### Scenario: No public address
- **WHEN** the instance is described
- **THEN** it has only a private IP address and no authorised networks

### Requirement: Cloud Run service with private egress
The `cloud-run` module SHALL deploy the image from Artifact Registry as a Cloud Run v2 service in `var.region`, running as the dedicated app service account, with Direct VPC egress on the subnet limited to private ranges, `min_instance_count = 1` and `max_instance_count = 2` until the review is over, and an `allUsers` invoker binding. The root SHALL output the service URL.

#### Scenario: Warm instance kept
- **WHEN** the service is described during the review period
- **THEN** its minimum instance count is 1

#### Scenario: Runs as app identity
- **WHEN** the service is described
- **THEN** its service account is the app SA, not the Compute default SA

#### Scenario: Reaches private database
- **WHEN** the app connects to the Cloud SQL private IP
- **THEN** the connection succeeds through Direct VPC egress
