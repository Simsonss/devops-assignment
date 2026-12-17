# Workload Identity Federation for GKE: IAM trusts the Kubernetes
# ServiceAccount itself. There is no Google service account and no key, so
# there is nothing to leak or rotate.
locals {
  member = join("", [
    "principal://iam.googleapis.com/projects/${var.project_number}",
    "/locations/global/workloadIdentityPools/${var.workload_pool}",
    "/subject/ns/${var.namespace}/sa/${var.service_account}",
  ])
}

# Access to these secrets only, not to every secret in the project.
resource "google_secret_manager_secret_iam_member" "read" {
  for_each = var.readable_secret_ids

  project   = var.project_id
  secret_id = each.value
  role      = "roles/secretmanager.secretAccessor"
  member    = local.member
}
