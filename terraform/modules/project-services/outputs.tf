output "enabled_services" {
  description = "Enabled API names; reference this to order other modules after enablement."
  value       = [for s in google_project_service.this : s.service]
}
