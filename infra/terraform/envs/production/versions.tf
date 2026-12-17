terraform {
  required_version = ">= 1.9"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.12"
    }
  }

  # State can hold sensitive values, so it lives in a private, versioned bucket.
  # The bucket name comes from: terraform init -backend-config=backend.hcl
  backend "gcs" {
    prefix = "production"
  }
}

provider "google" {
  project = var.project_id
  region  = var.region
}
