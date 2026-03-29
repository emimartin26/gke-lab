data "google_netblock_ip_ranges" "health_checkers" {
  range_type = "health-checkers"
}

data "google_project" "this" {
  project_id = var.project_id
}
