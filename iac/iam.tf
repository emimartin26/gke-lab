resource "google_service_account" "gke_nodes" {
  account_id   = "${var.cluster_name}-nodes-sa"
  display_name = "GKE node pool service account"
}

resource "google_project_iam_member" "gke_nodes" {
  for_each = toset([
    "roles/container.defaultNodeServiceAccount",
    "roles/artifactregistry.reader",
    "roles/stackdriver.resourceMetadata.writer",
  ])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.gke_nodes.email}"
}


#------------------------------------------------------
# Workload Identity
# Allows pods to authenticate to GCP APIs via a GSA
# without hardcoded credentials.
#
# Usage (in-cluster):
#   kubectl annotate serviceaccount default \
#     iam.gke.io/gcp-service-account=$(tofu output -raw wi_gsa_email)
#------------------------------------------------------
resource "google_service_account" "wi_gsa" {
  account_id   = "${var.cluster_name}-wi-gsa"
  display_name = "Workload Identity GSA"
}

resource "google_project_iam_member" "wi_gsa" {
  for_each = toset([
    "roles/cloudtrace.agent",
    "roles/monitoring.metricWriter",
    "roles/cloudprofiler.agent",
  ])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.wi_gsa.email}"
}

# Allows the KSA default/default to impersonate this GSA
resource "google_service_account_iam_member" "wi_binding" {
  service_account_id = google_service_account.wi_gsa.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "serviceAccount:${var.project_id}.svc.id.goog[default/default]"
}
