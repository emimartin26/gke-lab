variable "project_id" {
  description = "GCP project ID"
  type        = string
}

variable "project_number" {
  description = "GCP project number (needed for Workload Identity Federation principal)"
  type        = string
}

variable "secret_id" {
  description = "ID for the secret in Secret Manager"
  type        = string
  default     = "demo-api-key"
}

variable "secret_data" {
  description = "Secret value to store"
  type        = string
  sensitive   = true
}

variable "ksa_name" {
  description = "Kubernetes ServiceAccount name that will access the secret"
  type        = string
  default     = "default"
}

variable "ksa_namespace" {
  description = "Kubernetes namespace of the ServiceAccount"
  type        = string
  default     = "default"
}
