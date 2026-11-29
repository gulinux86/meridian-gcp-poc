resource "google_artifact_registry_repository" "this" {
  location      = var.region
  repository_id = var.repository_id
  format        = "DOCKER"
  description   = "Images for the Meridian PoC health service."
}

# ---------------------------------------------------------------------------
# Image builds run as a dedicated identity, not the Compute Engine default SA
# (which would otherwise need broad roles shared with every VM).
# ---------------------------------------------------------------------------
resource "google_service_account" "build" {
  account_id   = "${var.repository_id}-build"
  display_name = "Cloud Build: health image"
}

# Source tarballs uploaded by `gcloud builds submit`, kept in Terraform instead of the
# auto-created <project>_cloudbuild bucket.
resource "google_storage_bucket" "build_staging" {
  name     = "${var.project_id}-build-staging"
  location = var.region

  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = true # only build sources; teardown must not block on them

  lifecycle_rule {
    condition {
      age = 7
    }
    action {
      type = "Delete"
    }
  }
}

resource "google_storage_bucket_iam_member" "build_staging_read" {
  bucket = google_storage_bucket.build_staging.name
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${google_service_account.build.email}"
}

resource "google_artifact_registry_repository_iam_member" "build_push" {
  location   = google_artifact_registry_repository.this.location
  repository = google_artifact_registry_repository.this.name
  role       = "roles/artifactregistry.writer"
  member     = "serviceAccount:${google_service_account.build.email}"
}

# Build logs go to Cloud Logging only (app/cloudbuild.yaml: logging: CLOUD_LOGGING_ONLY).
resource "google_project_iam_member" "build_logs" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.build.email}"
}
