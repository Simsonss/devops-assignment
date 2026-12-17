# Nodes get their own identity. The default Compute Engine account has far
# broader permissions than a node needs.
resource "google_service_account" "nodes" {
  project      = var.project_id
  account_id   = "${var.name}-nodes"
  display_name = "GKE nodes of ${var.name}"
}

resource "google_project_iam_member" "nodes" {
  project = var.project_id
  role    = "roles/container.defaultNodeServiceAccount"
  member  = google_service_account.nodes.member
}

# Authorized networks filter the control plane's IP endpoints, which are off here.
#trivy:ignore:GCP-0061
resource "google_container_cluster" "this" {
  project  = var.project_id
  name     = var.name
  location = var.region # a region, not a zone: control plane in three zones

  network             = var.network_id
  subnetwork          = var.subnetwork_id
  deletion_protection = var.deletion_protection

  # Node pools are separate resources, so they can change without recreating
  # the cluster.
  remove_default_node_pool = true
  initial_node_count       = 1
  node_config {
    service_account = google_service_account.nodes.email
    shielded_instance_config {
      enable_secure_boot = true
    }
  }

  ip_allocation_policy {
    cluster_secondary_range_name  = var.pods_range_name
    services_secondary_range_name = var.services_range_name
  }

  private_cluster_config {
    enable_private_nodes = true
  }

  # Admins connect through the DNS endpoint, which checks IAM on every request.
  # The IP endpoint is off, so there is no address to expose or allowlist.
  control_plane_endpoints_config {
    dns_endpoint_config {
      allow_external_traffic = true
    }
    ip_endpoints_config {
      enabled = false
    }
  }

  # Dataplane V2 (Cilium) enforces NetworkPolicy.
  datapath_provider = "ADVANCED_DATAPATH"

  # Lets pods act as Google identities without key files.
  workload_identity_config {
    workload_pool = "${var.project_id}.svc.id.goog"
  }

  release_channel {
    channel = "REGULAR"
  }

  maintenance_policy {
    recurring_window {
      # Saturday and Sunday, 01:00 to 07:00 Bangkok time.
      start_time = "2026-01-02T18:00:00Z"
      end_time   = "2026-01-03T00:00:00Z"
      recurrence = "FREQ=WEEKLY;BYDAY=FR,SA"
    }
  }

  gateway_api_config {
    channel = "CHANNEL_STANDARD"
  }

  addons_config {
    dns_cache_config {
      enabled = true
    }
    gce_persistent_disk_csi_driver_config {
      enabled = true
    }
  }

  # Google manages the key by default. Set kms_key_name to control it yourself.
  dynamic "database_encryption" {
    for_each = var.kms_key_name == null ? [] : [var.kms_key_name]
    content {
      state    = "ENCRYPTED"
      key_name = database_encryption.value
    }
  }

  master_auth {
    client_certificate_config {
      issue_client_certificate = false
    }
  }

  security_posture_config {
    mode               = "BASIC"
    vulnerability_mode = "VULNERABILITY_DISABLED"
  }

  logging_config {
    enable_components = ["SYSTEM_COMPONENTS", "WORKLOADS"]
  }

  monitoring_config {
    enable_components = ["SYSTEM_COMPONENTS"]
  }

  resource_labels = var.labels

  lifecycle {
    # Only used while the temporary default pool exists.
    ignore_changes = [node_config, initial_node_count]
  }
}

resource "google_container_node_pool" "general" {
  project        = var.project_id
  name           = "general"
  cluster        = google_container_cluster.this.id
  node_locations = var.zones

  # These counts are per zone: three zones means at least three nodes.
  initial_node_count = var.min_nodes_per_zone
  autoscaling {
    min_node_count  = var.min_nodes_per_zone
    max_node_count  = var.max_nodes_per_zone
    location_policy = "BALANCED"
  }

  management {
    auto_repair  = true
    auto_upgrade = true
  }

  upgrade_settings {
    strategy        = "SURGE"
    max_surge       = 1
    max_unavailable = 0
  }

  node_config {
    machine_type    = var.machine_type
    image_type      = "COS_CONTAINERD"
    disk_type       = "pd-balanced"
    disk_size_gb    = 50
    service_account = google_service_account.nodes.email
    oauth_scopes    = ["https://www.googleapis.com/auth/cloud-platform"]
    labels          = var.labels

    shielded_instance_config {
      enable_secure_boot          = true
      enable_integrity_monitoring = true
    }

    # Pods see their own identity, never the node's.
    workload_metadata_config {
      mode = "GKE_METADATA"
    }

    metadata = {
      disable-legacy-endpoints = "true"
    }
  }

  lifecycle {
    # The autoscaler changes the size after creation.
    ignore_changes = [initial_node_count]
  }

  depends_on = [google_project_iam_member.nodes]
}
