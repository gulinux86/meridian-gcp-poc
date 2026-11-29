resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "${var.name_prefix}-github"
  display_name              = "GitHub Actions"
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-oidc"
  display_name                       = "GitHub OIDC"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }

  attribute_mapping = {
    "google.subject"          = "assertion.sub"
    "attribute.repository"    = "assertion.repository"
    "attribute.repository_id" = "assertion.repository_id"
    "attribute.ref"           = "assertion.ref"
    # Combined attribute so one principalSet can require BOTH the repository ID and the branch.
    "attribute.repository_id_ref" = "assertion.repository_id + ':' + assertion.ref"
  }

  # A2: only tokens from this repository (by numeric ID, so a recreated repo with the same name is rejected).
  attribute_condition = "assertion.repository_id == '${var.github_repository_id}'"
}

resource "google_service_account" "ci" {
  account_id   = "${var.name_prefix}-ci"
  display_name = "CI terraform plan (read-only)"
}

resource "google_service_account_iam_member" "wif" {
  service_account_id = google_service_account.ci.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository_id/${var.github_repository_id}"
}

# Read-only roles. No secretAccessor: write-only secret versions are refreshed without reading payloads.
resource "google_project_iam_member" "ci" {
  for_each = toset(["roles/viewer", "roles/iam.securityReviewer"])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.ci.email}"
}

resource "google_storage_bucket_iam_member" "state_read" {
  bucket = var.state_bucket
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.ci.email}"
}

# ---------------------------------------------------------------------------
# Image build identity for GitHub Actions: separate from the read-only plan SA.
# Only workflows from this repository ID AND refs/heads/main can impersonate it.
# ---------------------------------------------------------------------------
resource "google_service_account" "build" {
  account_id   = "${var.name_prefix}-gha-build"
  display_name = "GitHub Actions image build (main only)"
}

resource "google_service_account_iam_member" "build_wif" {
  service_account_id = google_service_account.build.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository_id_ref/${var.github_repository_id}:${var.build_ref}"
}

# Push rights on the one repository only; no project-level roles.
resource "google_artifact_registry_repository_iam_member" "build_push" {
  location   = var.artifact_repository_location
  repository = var.artifact_repository_name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.build.email}"
}
