# Read-only project access requested by Meridian. Member type is "group:" pending confirmation;
# switch to "user:" if IAM rejects it at apply time.
resource "google_project_iam_member" "hr_viewer" {
  project = var.project_id
  role    = "roles/viewer"
  member  = "group:gcp-hr@comm-it.cloud"
}
