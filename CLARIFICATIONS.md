# Clarifications

**To:** Platform Lead, Meridian Payments
**From:** Gustavo Nogueira, Google Cloud Architect, Commit
**Subject:** Meridian GCP proof of concept: questions and three points I would like to change

Hi,

Thanks for the brief. I'm starting on the proof of concept, and before I build anything there are three points where I'd recommend a different approach, and a few questions whose answers would change the design. Where I don't hear back, I'll proceed with the defaults below and document them.

**Three things I would not build as asked**

1. **Default VPC.** Cloud SQL private IP does not require the default VPC. It requires private services access (or Private Service Connect) on whichever VPC you use, so we can use a dedicated VPC and keep the database private. The default VPC is built for convenience, not for an environment your auditors will review, and I don't want the PoC to establish a pattern you would have to undo for production.
2. **Service account JSON key in a GitHub secret.** A long-lived key is the credential most likely to leak, and it conflicts with your auditors' stance on the database. I propose Workload Identity Federation: GitHub Actions authenticates with its short-lived OIDC token, with no key stored anywhere. If your platform team prefers to keep the existing service account, it can still be impersonated through the federation.
3. **Migrations from developer laptops.** "Never reachable from the internet" and "laptops connect" pull in opposite directions. For production I'd run migrations from the pipeline. For developers, I'd offer an audited private path (IAP tunnel to a bastion with no public IP, running the Cloud SQL Auth Proxy). Which would you prefer?

**Questions**

1. **Region and data residency:** Your customers are in Lithuania and Germany. Must their data stay in the EU? If US customers come later, would you run a separate US stack, or one multi-region platform?
2. **Compliance scope:** Which frameworks will your auditors assess this against (PCI DSS, ISO 27001, DORA, others)? This decides encryption keys, perimeter controls and logging.
3. **Availability targets:** What RPO and RTO do you expect for the production target? This decides high availability and backup design.
4. **Third-party provider:** Does it require a fixed outbound IP from us (an allowlist)? If so, I'll add controlled egress.
5. **Organisation:** Do you already have a GCP organisation, folder structure and org policies, or should the PoC assume a single standalone project?

**What I will do if I don't hear back**

I'll use a dedicated VPC with a private-only Cloud SQL, keyless GitHub authentication, an EU region, no real customer data, and a single standalone project. Each decision will be recorded in ASSUMPTIONS.md.

Best regards,
Gustavo Nogueira
