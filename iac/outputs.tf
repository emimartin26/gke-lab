output "connect" {
  description = "Command to configure kubectl"
  value       = "gcloud container clusters get-credentials ${var.cluster_name} --location ${var.zone} --project ${var.project_id} --dns-endpoint"
}
