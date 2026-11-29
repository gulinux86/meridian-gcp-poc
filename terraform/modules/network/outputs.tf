output "network_id" {
  value = google_compute_network.this.id
}

output "network_name" {
  value = google_compute_network.this.name
}

output "subnet_id" {
  value = google_compute_subnetwork.run.id
}

output "subnet_name" {
  value = google_compute_subnetwork.run.name
}

output "psa_connection_id" {
  description = "Reference to order Cloud SQL after the peering exists."
  value       = google_service_networking_connection.psa.id
}
