# Bucket comes from terraform/bootstrap: terraform init -backend-config=bucket=<name> -backend-config=prefix=envs/poc
terraform {
  backend "gcs" {}
}
