# Assumptions

Written after CLARIFICATIONS.md and before any design or code. Meridian has not answered, so each entry records the decision I took without an answer and why. Entries are not rewritten to match what was built; if the build deviates, the deviation is explained in the README.

## A. Objections raised in CLARIFICATIONS.md

### A1. Default VPC
- **Decision:** I create a dedicated VPC with one regional subnet and do not use the default VPC.
- **Reasoning:** Cloud SQL private IP needs private services access (or Private Service Connect) on the VPC in use. It does not need the default VPC, so the brief's premise does not force that choice. The PoC should reflect the production target, and the default VPC is not a network I would hand to a payments company's auditors.

### A2. Service account JSON key in a GitHub secret
- **Decision:** I do not create or store a service account key. GitHub Actions authenticates with Workload Identity Federation. The provider has an attribute condition limiting it to this repository, using the numeric repository ID.
- **Reasoning:** The brief also says no long-lived credentials may live in the repository. A key stored as a secret is a long-lived credential and would be the one most likely to leak. The existing service account can be impersonated through the federation if Meridian wants to keep it.
- **Consequence:** CI plans only. The pipeline uses a separate read-oriented service account and never applies.

### A3. Developer migrations from laptops
- **Decision:** The database has no public IP and no authorised networks. For the PoC I document the developer path (IAP tunnel to a bastion VM with no public IP, running the Cloud SQL Auth Proxy) and implement it only if time remains. For production I recommend running migrations from the pipeline.
- **Reasoning:** The Auth Proxy does not create connectivity; it needs a resource that can already reach the instance's VPC. A laptop is outside the VPC, so something inside must carry the traffic. IAP removes the need for a public address on that intermediary. I consider this suitable for development, not as the permanent production path.

## B. Questions in CLARIFICATIONS.md

### B1. Region and data residency
- **Decision:** An EU region, set by a Terraform variable. The default is `europe-west1`, matching the example in the exercise. No US resources are created.
- **Reasoning:** Customers are in Lithuania and Germany, so I assume their data must stay in the EU. Making the region a variable keeps the option of a separate US stack later. I have not measured latency to Vilnius or Germany; that would be part of choosing the production region.

### B2. Compliance scope
- **Decision:** I assume PCI DSS may apply and do not claim any compliance. I document in the README which controls the PoC leaves out (customer-managed keys, perimeter controls, audit logging).
- **Reasoning:** The PoC handles no real cardholder data, so formal scope cannot be assessed. Naming the gaps shows what production needs without pretending the PoC meets it.

### B3. Availability targets
- **Decision:** Single-zone Cloud SQL with the smallest suitable tier and no high availability. Cloud Run scales to its default behaviour. Deletion protection is off so the environment can be torn down after the review.
- **Reasoning:** No RPO or RTO was given and the brief allows a simplified environment. Production would need regional high availability, backups with point-in-time recovery and a tested restore; I will say so in the README.
- **Not implemented in the PoC, but recommended for production:** High availability for the database and a read replica. Both are left out only to keep the PoC simple and cheap. For a payments workload I would recommend both: high availability so a zone failure does not take the database down, and a read replica to offload read traffic and support recovery planning. Their exact configuration depends on the RPO and RTO that Meridian has not yet given.

### B4. Third-party provider and outbound IP
- **Decision:** I assume no fixed outbound IP is required. Egress from the service goes through Direct VPC egress limited to private ranges; public traffic leaves directly from Cloud Run.
- **Reasoning:** Without an allowlist requirement, Cloud NAT is extra cost and complexity. If the provider requires a fixed IP, I would route egress through Cloud NAT with a reserved address.

### B5. Organisation
- **Decision:** One standalone project, no organisation policies, no Shared VPC. All names and the project ID are variables.
- **Reasoning:** A free-trial project has no organisation. Production would have separate projects per environment, org policies (for example, disabling service account key creation) and a landing zone.

## C. Other assumptions

- **C1. Compute:** Cloud Run. The workload is one stateless HTTP API, so I do not want to operate a cluster or VMs for it. Cloud Run reaches the VPC through Direct VPC egress; Google recommends that over a Serverless VPC Access connector. The README justifies the choice against GKE Autopilot and Compute Engine.
- **C2. Private IP mechanism:** Private services access. It is the simplest to express in Terraform within the time budget. Google recommends Private Service Connect for new designs, and I would use it for production.
- **C3. Secrets:** Two secrets in Secret Manager. The app's own service account has `secretAccessor` on those two secrets only. The handler reads them through the Secret Manager API on each `/health` request, so the `secret` field reflects a real read.
- **C4. Secret values:** The database password is generated by Terraform, so it exists in the state file. The state bucket is private, versioned and restricted to the deployer. In production I would generate and rotate the password outside Terraform. No real third-party provider exists here, so the API token is a placeholder value; production would set the real value out of band.
- **C5. State bootstrap:** The state bucket is created by a small bootstrap configuration with local state, then state is migrated to the bucket. This first apply runs with my own user credentials. Nothing is created in the console and no key file is used.
- **C6. Health contract:** `db` is `ok` only when a `SELECT 1` against Cloud SQL succeeds in that request, otherwise `error`. `secret` follows the same rule for the Secret Manager read. `commit` is the short SHA used as the image tag and passed as an environment variable at deploy time. `region` comes from the Terraform variable.
- **C7. Public exposure:** The Cloud Run service allows unauthenticated access because `/health` must be public. The API exposes no other route.
- **C8. Data:** No real or personal data is used anywhere.
- **C9. Pipeline:** `terraform plan` runs on pull requests only. `apply` is run by me manually, never from CI, for this exercise.
- **C10. Cost and teardown:** Everything uses the smallest viable sizes and is torn down after the review.
- C11 (added during build): CI also builds and publishes the image. A second, separate identity (meridian-poc-gha-build) can push to the Artifact Registry repository only, and only from workflows running on refs/heads/main of this repository ID. The plan identity stays read-only.
- C12 (added during build): Apply is now automated on pushes to main, behind a manual approval; this supersedes the "apply is manual" part of C9 (plan on pull requests is unchanged). A third identity (meridian-poc-gha-apply) can be impersonated only from refs/heads/main of this repository ID. It holds 11 predefined roles and no basic roles, but it is effectively owner-equivalent because the Terraform it applies manages IAM. The control is the GitHub Environment "production" with a required reviewer. Requiring that environment in the identity's token is designed (openspec/changes/add-cd-apply, D7) but not applied. The workflow plans with the read-only identity, applies that same saved plan after approval, then runs the smoke check. The bootstrap resources (state bucket, first service accounts) are still applied by hand.
