# ---------------------------------------------------------------------------
# CD apply identity (change add-cd-apply, design D1/D2).
# Only workflows from this repository ID on refs/heads/main may impersonate it.
# No basic roles: one predefined role per group of resource types this config manages.
# Residual risk: projectIamAdmin + serviceAccountAdmin + workloadIdentityPoolAdmin make it
# owner-equivalent; the GitHub Environment "production" approval is the real gate.
# ---------------------------------------------------------------------------
locals {
  gha_apply_roles = toset([
    "roles/serviceusage.serviceUsageAdmin",  # google_project_service
    "roles/compute.networkAdmin",            # network, subnetwork, global_address, service_networking_connection, subnet use
    "roles/cloudsql.admin",                  # sql_database_instance, sql_database, sql_user
    "roles/secretmanager.admin",             # secret, secret_version, secret_iam_member
    "roles/artifactregistry.admin",          # artifact_registry_repository, repository_iam_member
    "roles/run.admin",                       # cloud_run_v2_service, service_iam_member
    "roles/iam.serviceAccountAdmin",         # service_account, service_account_iam_member
    "roles/resourcemanager.projectIamAdmin", # project_iam_member
    "roles/iam.workloadIdentityPoolAdmin",   # workload_identity_pool, pool_provider
    "roles/storage.admin",                   # storage_bucket, bucket_iam_member, state read/write + lock
  ])
}

resource "google_service_account" "gha_apply" {
  count = var.enable_github_wif ? 1 : 0

  account_id   = "${var.name_prefix}-gha-apply"
  display_name = "GitHub Actions terraform apply (main only)"
}

resource "google_service_account_iam_member" "gha_apply_wif" {
  count = var.enable_github_wif ? 1 : 0

  service_account_id = google_service_account.gha_apply[0].name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${module.github_wif[0].pool_name}/attribute.repository_id_ref/${var.github_repository_id}:refs/heads/main"
}

resource "google_project_iam_member" "gha_apply" {
  for_each = var.enable_github_wif ? local.gha_apply_roles : toset([])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.gha_apply[0].email}"
}

# actAs on the app SA only (Cloud Run runs as it), not project-wide serviceAccountUser.
resource "google_service_account_iam_member" "gha_apply_act_as_app" {
  count = var.enable_github_wif ? 1 : 0

  service_account_id = google_service_account.app.name
  role               = "roles/iam.serviceAccountUser"
  member             = "serviceAccount:${google_service_account.gha_apply[0].email}"
}
