module "secret_manager" {
  source = "./modules/secret-manager"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  secret_id      = "demo-api-key"
  secret_data    = "change-me-super-secret-value"
  ksa_name       = "default"
  ksa_namespace  = "default"
}
