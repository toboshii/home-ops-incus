# Variables for the other apps are in platform/disabled/secret-variables.tf.
variable "airvpn_address" {
  type      = string
  sensitive = true
}

variable "airvpn_forwarded_port" {
  type      = string
  sensitive = true
}

variable "airvpn_preshared_key" {
  type      = string
  sensitive = true
}

variable "airvpn_private_key" {
  type      = string
  sensitive = true
}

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

variable "netops_deploy_github_token" {
  type      = string
  sensitive = true
}

variable "netops_deploy_ssh_key" {
  type      = string
  sensitive = true
}

variable "paperless_db_password" {
  type      = string
  sensitive = true
}

variable "postgres_authentik_password" {
  type      = string
  sensitive = true
}

variable "postgres_exporter_password" {
  type      = string
  sensitive = true
}

variable "postgres_grafana_password" {
  type      = string
  sensitive = true
}

variable "postgres_immich_password" {
  type      = string
  sensitive = true
}

variable "postgres_mail_archiver_password" {
  type      = string
  sensitive = true
}

variable "postgres_miniflux_password" {
  type      = string
  sensitive = true
}

variable "postgres_ntfy_password" {
  type      = string
  sensitive = true
}

variable "postgres_silo_password" {
  type      = string
  sensitive = true
}

variable "postgres_superuser_password" {
  type      = string
  sensitive = true
}

variable "postgres_vaultwarden_password" {
  type      = string
  sensitive = true
}

variable "grafana_client_id" {
  type      = string
  sensitive = true
}

variable "grafana_client_secret" {
  type      = string
  sensitive = true
}

variable "pocket_id_api_key" {
  type      = string
  sensitive = true
}

variable "pocket_id_encryption_key" {
  type      = string
  sensitive = true
}

variable "tinyauth_client_id" {
  type      = string
  sensitive = true
}

variable "tinyauth_client_secret" {
  type      = string
  sensitive = true
}

variable "ntfy_database_url" {
  type      = string
  sensitive = true
}

variable "ntfy_grafana_hash" {
  type      = string
  sensitive = true
}

variable "ntfy_grafana_token" {
  type      = string
  sensitive = true
}

variable "ntfy_homeops_hash" {
  type      = string
  sensitive = true
}

variable "ntfy_homeops_token" {
  type      = string
  sensitive = true
}

variable "ntfy_netops_hash" {
  type      = string
  sensitive = true
}

variable "ntfy_netops_token" {
  type      = string
  sensitive = true
}

variable "ntfy_reader_hash" {
  type      = string
  sensitive = true
}

variable "ntfy_web_push_keys" {
  type      = string
  sensitive = true
}

variable "prowlarr_api_key" {
  type      = string
  sensitive = true
}

variable "radarr_api_key" {
  type      = string
  sensitive = true
}

variable "recyclarr_api_key" {
  type      = string
  sensitive = true
}

variable "sabnzbd_api_key" {
  type      = string
  sensitive = true
}

variable "sabnzbd_nzb_key" {
  type      = string
  sensitive = true
}

variable "silo_database_url" {
  type      = string
  sensitive = true
}

variable "silo_secret_key" {
  type      = string
  sensitive = true
}

variable "sonarr_anime_api_key" {
  type      = string
  sensitive = true
}

variable "sonarr_api_key" {
  type      = string
  sensitive = true
}
