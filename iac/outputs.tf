output "connect" {
  description = "Command to configure kubectl"
  value       = "gcloud container clusters get-credentials ${var.cluster_name} --location ${var.zone} --project ${var.project_id} --dns-endpoint"
}

output "wi_gsa_email" {
  description = "Workload Identity GSA email. Annotate a KSA with this to enable GCP API access from pods"
  value       = google_service_account.wi_gsa.email
}
