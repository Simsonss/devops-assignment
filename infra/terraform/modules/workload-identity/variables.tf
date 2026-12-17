variable "project_id" {
  type = string
}

variable "project_number" {
  type        = string
  description = "The numeric project number. IAM principals do not accept the project ID here."
}

variable "workload_pool" {
  type = string
}

variable "namespace" {
  type = string
}

variable "service_account" {
  type        = string
  description = "Name of the Kubernetes ServiceAccount."
}

variable "readable_secret_ids" {
  type        = map(string)
  description = "Secret Manager secrets the workload may read. Keys are labels known at plan time."
  default     = {}
}
