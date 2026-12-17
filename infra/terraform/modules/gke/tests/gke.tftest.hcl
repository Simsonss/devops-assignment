mock_provider "google" {}

variables {
  project_id          = "test-project"
  region              = "asia-southeast1"
  zones               = ["asia-southeast1-a", "asia-southeast1-b", "asia-southeast1-c"]
  name                = "test"
  network_id          = "projects/test-project/global/networks/test"
  subnetwork_id       = "projects/test-project/regions/asia-southeast1/subnetworks/test"
  pods_range_name     = "pods"
  services_range_name = "services"
}

run "secure_and_highly_available" {
  command = plan

  assert {
    condition     = google_container_cluster.this.location == "asia-southeast1"
    error_message = "The cluster must be regional."
  }
  assert {
    condition     = google_container_cluster.this.private_cluster_config[0].enable_private_nodes
    error_message = "Nodes must be private."
  }
  assert {
    condition     = !google_container_cluster.this.control_plane_endpoints_config[0].ip_endpoints_config[0].enabled
    error_message = "The control plane must not have an IP endpoint."
  }
  assert {
    condition     = google_container_cluster.this.deletion_protection
    error_message = "Deletion protection must be on by default."
  }
  assert {
    condition     = google_container_node_pool.general.node_config[0].workload_metadata_config[0].mode == "GKE_METADATA"
    error_message = "Pods must not reach the node's credentials."
  }
}

run "rejects_fewer_than_three_zones" {
  command = plan
  variables {
    zones = ["asia-southeast1-a", "asia-southeast1-a", "asia-southeast1-b"]
  }
  expect_failures = [var.zones]
}
