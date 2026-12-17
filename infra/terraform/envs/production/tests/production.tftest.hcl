# Runs without Google credentials: the provider is mocked. This proves the
# configuration's own logic, not how Google Cloud behaves.
mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "123456789012" }
  }
  mock_resource "google_service_account" {
    defaults = {
      email  = "nodes@test-project.iam.gserviceaccount.com"
      member = "serviceAccount:nodes@test-project.iam.gserviceaccount.com"
    }
  }
}

variables {
  project_id = "test-project"
}

run "app_identity_matches_kubernetes" {
  command = apply

  assert {
    condition     = module.gke.workload_pool == "test-project.svc.id.goog"
    error_message = "Workload Identity must be enabled."
  }

  assert {
    condition     = module.hello_api_identity.member == "principal://iam.googleapis.com/projects/123456789012/locations/global/workloadIdentityPools/test-project.svc.id.goog/subject/ns/hello-api/sa/hello-api"
    error_message = "IAM must trust the ServiceAccount used in deploy/base."
  }
}
