# Grant the KSA (via Workload Identity Federation) permission to read this secret
# The CSI driver authenticates as the pod's KSA principal
resource "google_secret_manager_secret_iam_member" "accessor" {
  secret_id = google_secret_manager_secret.this.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "principal://iam.googleapis.com/projects/${var.project_number}/locations/global/workloadIdentityPools/${var.project_id}.svc.id.goog/subject/ns/${var.ksa_namespace}/sa/${var.ksa_name}"
}
