output "secret_names" {
  description = "Logical key => full resource name (projects/<p>/secrets/<id>), as the app expects."
  value       = { for k, s in google_secret_manager_secret.this : k => s.id }
}

output "accessor_bindings" {
  description = "Reference to order consumers after the IAM grants exist."
  value       = [for b in google_secret_manager_secret_iam_member.accessor : b.id]
}
