# Variables for the other apps are in platform/disabled/secret-variables.tf.
variable "cloudflared_tunnel_token" {
  type      = string
  sensitive = true
}

variable "traefik_cf_dns_api_token" {
  type      = string
  sensitive = true
}

variable "grafana_admin_password" {
  type      = string
  sensitive = true
}

variable "incus_metrics_cert" {
  type      = string
  sensitive = true
}

variable "incus_metrics_key" {
  type      = string
  sensitive = true
}
