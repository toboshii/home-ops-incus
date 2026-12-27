variable "domain" {
  description = "Base domain."
  type        = string
}

variable "incus_acme_token" {
  description = "Cloudflare DNS token for Incus ACME certificates."
  type        = string
  sensitive   = true
}

variable "native_logging" {
  description = "Send Incus events to native Loki after the endpoint is ready."
  type        = bool
  default     = true
}

resource "incus_server" "acme" {
  config = merge({
    "acme.agree_tos"            = "true"
    "acme.ca_url"               = "https://acme-v02.api.letsencrypt.org/directory"
    "acme.domain"               = "baka.${var.domain}"
    "acme.email"                = "homelab@${var.domain}"
    "acme.challenge"            = "DNS-01"
    "acme.provider"             = "cloudflare"
    "acme.provider.environment" = "CF_DNS_API_TOKEN=${var.incus_acme_token}"
    "acme.provider.resolvers"   = "1.1.1.1:53,1.0.0.1:53"
    "authorization.scriptlet"   = file("authorization.star")
    # The certificate project list then only applies through the scriptlet.
    "authorization.client.tls-restricted" = "scriptlet"
    "storage.images_volume"               = "${incus_storage_volume.images.pool}/${incus_storage_volume.images.name}"
    }, var.native_logging ? {
    "logging.homelab.target.type"    = "loki"
    "logging.homelab.target.address" = "http://10.100.0.26:3100"
    "logging.homelab.types"          = "logging,lifecycle,network-acl"
  } : {})
}
