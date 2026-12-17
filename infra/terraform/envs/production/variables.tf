variable "project_id" {
  type = string
}

variable "region" {
  type    = string
  default = "asia-southeast1"
}

variable "zones" {
  type    = list(string)
  default = ["asia-southeast1-a", "asia-southeast1-b", "asia-southeast1-c"]
}

variable "domain" {
  type        = string
  description = "Public host name. Must match the HTTPRoute in deploy/overlays/production."
  default     = "hello.example.com"
}
