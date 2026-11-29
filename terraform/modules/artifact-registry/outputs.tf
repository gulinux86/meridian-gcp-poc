output "repository_url" {
  value = "${var.region}-docker.pkg.dev/${var.project_id}/${google_artifact_registry_repository.this.repository_id}"
}

output "build_service_account" {
  description = "Full resource name for gcloud builds submit --service-account."
  value       = google_service_account.build.id
}

output "build_staging_bucket" {
  value = google_storage_bucket.build_staging.name
}

output "repository_name" {
  value = google_artifact_registry_repository.this.repository_id
}

output "repository_location" {
  value = google_artifact_registry_repository.this.location
}
