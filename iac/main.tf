resource "google_container_cluster" "primary" {
  provider = google-beta

  name     = var.cluster_name
  location = var.zone  # zonal = free tier eligible

  # Create and immediately delete default node pool to use the managed one below
  remove_default_node_pool = true
  initial_node_count       = 1

  network    = google_compute_network.k8s.id
  subnetwork = google_compute_subnetwork.k8s.id

  # VPC-native: pods get real VPC IPs (required for most GKE features)
  networking_mode = "VPC_NATIVE"
  ip_allocation_policy {
    cluster_ipv4_cidr_block  = "10.0.0.0/16"  # pod IPs (~65k)
    services_ipv4_cidr_block = "10.1.0.0/20"  # service IPs (~4k)
  }

  # Control plane has no public IP, but accessible via DNS endpoint (no VPN needed)
  private_cluster_config {
    enable_private_endpoint = true
    enable_private_nodes    = false  # nodes have public IPs, no NAT needed
  }

  control_plane_endpoints_config {
    dns_endpoint_config {
      allow_external_traffic = true  # access via gcloud + IAM, no VPN required
    }
  }

  master_authorized_networks_config {}

  # Cilium/eBPF dataplane: better performance than iptables + built-in network policy
  datapath_provider = "ADVANCED_DATAPATH"

  # Workload Identity: pods authenticate to GCP APIs without hardcoded credentials
  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  enable_shielded_nodes = true  # cryptographic node identity verification

  release_channel {
    channel = "REGULAR"  # auto-upgrade to stable K8s versions
  }

  maintenance_policy {
    daily_maintenance_window {
      start_time = "03:00"  # UTC
    }
  }

  addons_config {
    horizontal_pod_autoscaling {
      disabled = false  # scales pod replicas based on CPU/memory
    }
    http_load_balancing {
      disabled = false  # creates GCP load balancers from Ingress resources
    }
    gcp_filestore_csi_driver_config {
      enabled = false
    }
    gcs_fuse_csi_driver_config {
      enabled = false
    }
  }

  # Secret Manager CSI Driver (top-level block, not inside addons_config)
  secret_manager_config {
    enabled = true  # installs Secrets Store CSI Driver + GCP provider
  }

  deletion_protection = false
}

resource "google_container_node_pool" "primary" {
  provider = google-beta

  name     = "main"
  location = var.zone
  cluster  = google_container_cluster.primary.id

  initial_node_count = 1
  autoscaling {
    min_node_count = 1
    max_node_count = 3
  }

  management {
    auto_repair  = true  # GKE replaces unhealthy nodes automatically
    auto_upgrade = true  # keeps node version in sync with control plane
  }

  node_config {
    spot         = true         # ~70% cheaper than on-demand, can be preempted
    machine_type = "e2-medium"  # 2 vCPU, 4 GB RAM — free tier eligible
    disk_size_gb = 50
    image_type   = "COS_CONTAINERD"

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    service_account = google_service_account.gke_nodes.email
    oauth_scopes = [
      "https://www.googleapis.com/auth/devstorage.read_only",
      "https://www.googleapis.com/auth/logging.write",
      "https://www.googleapis.com/auth/monitoring",
      "https://www.googleapis.com/auth/servicecontrol",
      "https://www.googleapis.com/auth/service.management.readonly",
      "https://www.googleapis.com/auth/trace.append",
    ]

    metadata = {
      disable-legacy-endpoints = "true"  # blocks SSRF via old metadata API
    }

    kubelet_config {
      insecure_kubelet_readonly_port_enabled = "FALSE"  # closes unauthenticated port 10255
    }

    # Workload Identity at node level: pods see GKE metadata server, not VM credentials
    workload_metadata_config {
      mode = "GKE_METADATA"
    }
  }
}
