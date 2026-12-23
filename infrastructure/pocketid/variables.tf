variable "domain" {
  description = "Base domain."
  type        = string
}

variable "pocket_id_api_key" {
  description = "Pocket ID static API key."
  type        = string
  sensitive   = true
}

variable "grafana_client_id" {
  description = "Grafana OAuth client ID."
  type        = string
}

variable "grafana_client_secret" {
  description = "Grafana OAuth client secret."
  type        = string
  sensitive   = true
}

variable "tinyauth_client_id" {
  description = "Tinyauth OAuth client ID."
  type        = string
}

variable "tinyauth_client_secret" {
  description = "Tinyauth OAuth client secret."
  type        = string
  sensitive   = true
}
