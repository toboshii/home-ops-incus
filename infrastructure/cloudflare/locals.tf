variable "domain" {
  description = "Base domain."
  type        = string
}

locals {
  account_id = data.cloudflare_zone.main.account.id
  zone_id    = data.cloudflare_zone.main.id
  domain     = var.domain

  # ISO 3166-1 alpha-2 code. "XX" blocks everyone until it is set.
  allowed_country = "US"

  hostnames = toset([
    for app in [
      "whoami",
    ] : "${app}.${local.domain}"
  ])
}
