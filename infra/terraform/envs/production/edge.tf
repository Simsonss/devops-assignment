# Public address and managed TLS certificate used by the Gateway in
# deploy/overlays/production/gateway.yaml.
resource "google_compute_global_address" "hello_api" {
  project    = var.project_id
  name       = "hello-api"
  depends_on = [google_project_service.this]
}

resource "google_certificate_manager_dns_authorization" "hello_api" {
  project    = var.project_id
  name       = "hello-api"
  domain     = var.domain
  depends_on = [google_project_service.this]
}

resource "google_certificate_manager_certificate" "hello_api" {
  project = var.project_id
  name    = "hello-api"
  managed {
    domains            = [var.domain]
    dns_authorizations = [google_certificate_manager_dns_authorization.hello_api.id]
  }
}

resource "google_certificate_manager_certificate_map" "hello_api" {
  project    = var.project_id
  name       = "hello-api"
  depends_on = [google_project_service.this]
}

resource "google_certificate_manager_certificate_map_entry" "hello_api" {
  project      = var.project_id
  name         = "hello-api"
  map          = google_certificate_manager_certificate_map.hello_api.name
  certificates = [google_certificate_manager_certificate.hello_api.id]
  hostname     = var.domain
}
