variable "project_id" {
  type = string
}

variable "region" {
  type = string
}

variable "name" {
  type        = string
  description = "Prefix for all network resources."
}

variable "nodes_cidr" {
  type = string
}

variable "pods_cidr" {
  type        = string
  description = "Each node takes a /24 from this range by default, so it limits cluster size."
}

variable "services_cidr" {
  type = string
}
