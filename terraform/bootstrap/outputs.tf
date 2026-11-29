output "state_bucket_name" {
  description = "Pass to the root with -backend-config=bucket=<value>."
  value       = google_storage_bucket.tfstate.name
}
