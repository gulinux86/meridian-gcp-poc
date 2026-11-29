output "workload_identity_provider" {
  description = "Set as the GitHub repository variable GCP_WIF_PROVIDER."
  value       = google_iam_workload_identity_pool_provider.github.name
}

output "ci_service_account_email" {
  description = "Set as the GitHub repository variable GCP_CI_SA."
  value       = google_service_account.ci.email
}

output "build_service_account_email" {
  description = "Set as the GitHub repository variable GCP_BUILD_SA."
  value       = google_service_account.build.email
}

output "pool_name" {
  description = "Full resource name of the WIF pool, for principalSet bindings outside this module."
  value       = google_iam_workload_identity_pool.github.name
}
