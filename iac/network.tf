resource "google_compute_network" "k8s" {
  name                    = "${var.cluster_name}-vpc"
  auto_create_subnetworks = false
}

resource "google_compute_subnetwork" "k8s" {
  name                     = "${var.cluster_name}-subnet"
  ip_cidr_range            = "192.168.0.0/24"  # up to 254 nodes
  network                  = google_compute_network.k8s.id
  private_ip_google_access = true
  region                   = var.region
}

# Required for GCP load balancer health checks
resource "google_compute_firewall" "lb_health_check" {
  name          = "${var.cluster_name}-allow-health-check"
  network       = google_compute_network.k8s.name
  direction     = "INGRESS"
  source_ranges = data.google_netblock_ip_ranges.health_checkers.cidr_blocks_ipv4

  allow {
    protocol = "tcp"
  }
}
