locals {
  name   = "hello-production"
  labels = { environment = "production", managed-by = "terraform" }
}

resource "google_project_service" "this" {
  for_each = toset([
    "certificatemanager.googleapis.com",
    "compute.googleapis.com",
    "container.googleapis.com",
    "dns.googleapis.com",
    "iam.googleapis.com",
    "secretmanager.googleapis.com",
  ])
  project            = var.project_id
  service            = each.value
  disable_on_destroy = false
}

data "google_project" "this" {
  project_id = var.project_id
}

module "network" {
  source = "../../modules/network"

  project_id    = var.project_id
  region        = var.region
  name          = local.name
  nodes_cidr    = "10.10.0.0/20"
  pods_cidr     = "10.20.0.0/16"
  services_cidr = "10.30.0.0/20"

  depends_on = [google_project_service.this]
}

module "gke" {
  source = "../../modules/gke"

  project_id          = var.project_id
  region              = var.region
  zones               = var.zones
  name                = local.name
  network_id          = module.network.network_id
  subnetwork_id       = module.network.subnetwork_id
  pods_range_name     = module.network.pods_range_name
  services_range_name = module.network.services_range_name
  labels              = local.labels
}

# Example secret for the app. Terraform creates the container only; add the
# value with gcloud, so it never appears in code or state.
resource "google_secret_manager_secret" "example" {
  project   = var.project_id
  secret_id = "hello-api-example"
  labels    = local.labels
  replication {
    auto {}
  }
  depends_on = [google_project_service.this]
}

module "hello_api_identity" {
  source = "../../modules/workload-identity"

  project_id          = var.project_id
  project_number      = data.google_project.this.number
  workload_pool       = module.gke.workload_pool
  namespace           = "hello-api"
  service_account     = "hello-api"
  readable_secret_ids = { example = google_secret_manager_secret.example.secret_id }
}
