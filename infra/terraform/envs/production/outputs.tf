output "get_credentials_command" {
  value = "gcloud container clusters get-credentials ${module.gke.cluster_name} --region ${var.region} --project ${var.project_id} --dns-endpoint"
}

output "dns_records" {
  description = "Create these records at your DNS provider."
  value = {
    app         = { name = var.domain, type = "A", value = google_compute_global_address.hello_api.address }
    certificate = google_certificate_manager_dns_authorization.hello_api.dns_resource_record
  }
}

output "hello_api_iam_member" {
  value = module.hello_api_identity.member
}
