output "region" {
  value = var.region
}

output "repository_url" {
  value = module.artifact_registry.repository_url
}

output "service_url" {
  value = module.cloud_run.service_url
}

output "health_url" {
  value = "${module.cloud_run.service_url}/health"
}

output "db_private_ip" {
  value = module.database.private_ip
}

output "app_service_account" {
  value = google_service_account.app.email
}

output "workload_identity_provider" {
  description = "GitHub repository variable GCP_WIF_PROVIDER."
  value       = try(module.github_wif[0].workload_identity_provider, null)
}

output "ci_service_account" {
  description = "GitHub repository variable GCP_CI_SA."
  value       = try(module.github_wif[0].ci_service_account_email, null)
}

output "build_service_account" {
  value = module.artifact_registry.build_service_account
}

output "build_staging_bucket" {
  value = module.artifact_registry.build_staging_bucket
}

output "gha_build_service_account" {
  description = "GitHub repository variable GCP_BUILD_SA."
  value       = try(module.github_wif[0].build_service_account_email, null)
}

output "gha_apply_service_account" {
  description = "GitHub repository variable GCP_APPLY_SA."
  value       = try(google_service_account.gha_apply[0].email, null)
}
