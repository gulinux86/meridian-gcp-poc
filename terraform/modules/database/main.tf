resource "google_sql_database_instance" "this" {
  name                = "${var.name_prefix}-pg"
  region              = var.region
  database_version    = "POSTGRES_16"
  deletion_protection = false

  settings {
    tier                        = var.tier
    edition                     = var.edition
    availability_type           = "ZONAL"
    disk_size                   = 10
    deletion_protection_enabled = false

    ip_configuration {
      ipv4_enabled    = false
      private_network = var.network_id
      ssl_mode        = "ENCRYPTED_ONLY"
    }

    backup_configuration {
      enabled                        = true
      point_in_time_recovery_enabled = false
    }
  }

  lifecycle {
    precondition {
      condition     = !can(regex("^db-(f1|g1)-", var.tier)) || var.edition == "ENTERPRISE"
      error_message = "Shared-core tiers (db-f1-*, db-g1-*) require edition = \"ENTERPRISE\"; PostgreSQL 16+ defaults to ENTERPRISE_PLUS, which rejects them."
    }
  }
}

resource "google_sql_database" "app" {
  name     = var.db_name
  instance = google_sql_database_instance.this.name
}

resource "google_sql_user" "app" {
  name     = var.db_user
  instance = google_sql_database_instance.this.name

  password_wo         = var.password
  password_wo_version = var.password_version

  # Postgres refuses to drop a role that owns objects; abandon it, the instance is deleted anyway.
  deletion_policy = "ABANDON"
}
