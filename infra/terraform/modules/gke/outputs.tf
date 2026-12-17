output "cluster_name" {
  value = google_container_cluster.this.name
}

output "workload_pool" {
  value = google_container_cluster.this.workload_identity_config[0].workload_pool
}

output "node_service_account_email" {
  value = google_service_account.nodes.email
}
