resource "google_secret_manager_secret" "this" {
  for_each = var.secret_ids

  secret_id = each.value

  replication {
    user_managed {
      replicas {
        location = var.region
      }
    }
  }
}

resource "google_secret_manager_secret_version" "this" {
  for_each = var.secret_ids

  secret                 = google_secret_manager_secret.this[each.key].id
  secret_data_wo         = var.secret_values[each.key]
  secret_data_wo_version = var.data_version
}

# Least privilege (C3): accessor on these secrets only, never at project level.
resource "google_secret_manager_secret_iam_member" "accessor" {
  for_each = var.secret_ids

  secret_id = google_secret_manager_secret.this[each.key].id
  role      = "roles/secretmanager.secretAccessor"
  member    = var.accessor_member
}
