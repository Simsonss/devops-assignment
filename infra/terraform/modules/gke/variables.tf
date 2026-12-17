variable "project_id" {
  type = string
}

variable "region" {
  type = string
}

variable "zones" {
  type        = list(string)
  description = "Zones for the node pool."
  validation {
    condition     = length(distinct(var.zones)) >= 3
    error_message = "Use at least three different zones, so the app survives losing one."
  }
}

variable "name" {
  type = string
}

variable "network_id" {
  type = string
}

variable "subnetwork_id" {
  type = string
}

variable "pods_range_name" {
  type = string
}

variable "services_range_name" {
  type = string
}

variable "machine_type" {
  type    = string
  default = "e2-standard-4"
}

variable "min_nodes_per_zone" {
  type    = number
  default = 1
}

variable "max_nodes_per_zone" {
  type    = number
  default = 4
}

variable "deletion_protection" {
  type    = bool
  default = true
}

variable "kms_key_name" {
  type        = string
  default     = null
  description = "Cloud KMS key that encrypts Kubernetes Secrets in etcd."
}

variable "labels" {
  type    = map(string)
  default = {}
}
