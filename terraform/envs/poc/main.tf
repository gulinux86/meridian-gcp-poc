module "project_services" {
  source = "../../modules/project-services"
}

module "network" {
  source = "../../modules/network"

  name_prefix = var.name_prefix
  region      = var.region
  subnet_cidr = var.subnet_cidr

  depends_on = [module.project_services]
}

# ---------------------------------------------------------------------------
# Secret values (deviation from C4, approved): generated as ephemeral values and passed only to
# write-only arguments, so they never reach state. Generated here, once per run, because the same
# value must go to both Cloud SQL and Secret Manager.
# ---------------------------------------------------------------------------
ephemeral "random_password" "db" {
  length  = 32
  special = false
}

ephemeral "random_password" "api_token" {
  length  = 40
  special = false
}

# The app's own identity (C3). Declared in the root because two boundaries use it:
# secrets grants it access, cloud-run runs as it.
resource "google_service_account" "app" {
  account_id   = "${var.name_prefix}-app"
  display_name = "Meridian PoC health service"

  depends_on = [module.project_services]
}

resource "google_project_iam_member" "app_log_writer" {
  project = var.project_id
  role    = "roles/logging.logWriter"
  member  = "serviceAccount:${google_service_account.app.email}"
}

module "database" {
  source = "../../modules/database"

  name_prefix      = var.name_prefix
  region           = var.region
  network_id       = module.network.network_id
  tier             = var.db_tier
  password         = ephemeral.random_password.db.result
  password_version = var.secret_version

  # Cloud SQL private IP needs the private services access peering to exist first.
  depends_on = [module.network]
}

module "secrets" {
  source = "../../modules/secrets"

  region = var.region
  secret_ids = {
    db_password = "${var.name_prefix}-db-password"
    api_token   = "${var.name_prefix}-third-party-api-token"
  }
  secret_values = {
    db_password = ephemeral.random_password.db.result
    api_token   = ephemeral.random_password.api_token.result # placeholder token (C4)
  }
  data_version    = var.secret_version
  accessor_member = "serviceAccount:${google_service_account.app.email}"

  depends_on = [module.project_services]
}

module "artifact_registry" {
  source = "../../modules/artifact-registry"

  project_id    = var.project_id
  region        = var.region
  repository_id = var.name_prefix

  depends_on = [module.project_services]
}

module "cloud_run" {
  source = "../../modules/cloud-run"

  name                  = "${var.name_prefix}-health"
  region                = var.region
  image                 = "${module.artifact_registry.repository_url}/health:${var.image_tag}"
  service_account_email = google_service_account.app.email
  network_id            = module.network.network_id
  subnet_id             = module.network.subnet_id
  min_instances         = var.min_instances

  env = {
    CANDIDATE_NAME     = var.candidate_name
    COMMIT_SHA         = var.image_tag
    REGION             = var.region
    DB_HOST            = module.database.private_ip
    DB_NAME            = module.database.db_name
    DB_USER            = module.database.db_user
    DB_PASSWORD_SECRET = module.secrets.secret_names["db_password"]
    API_TOKEN_SECRET   = module.secrets.secret_names["api_token"]
  }

  # Grants first, so the first request on the first revision can already read the secrets.
  depends_on = [module.secrets, google_project_iam_member.app_log_writer]
}

module "github_wif" {
  source = "../../modules/github-wif"
  count  = var.enable_github_wif ? 1 : 0

  name_prefix          = var.name_prefix
  project_id           = var.project_id
  github_repository_id = var.github_repository_id
  state_bucket         = var.state_bucket

  artifact_repository_location = module.artifact_registry.repository_location
  artifact_repository_name     = module.artifact_registry.repository_name

  depends_on = [module.project_services]
}
