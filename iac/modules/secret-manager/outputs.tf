output "secret_name" {
  description = "Full resource name of the secret"
  value       = google_secret_manager_secret.this.id
}

output "secret_version" {
  description = "Full resource name of the latest secret version"
  value       = google_secret_manager_secret_version.this.id
}
