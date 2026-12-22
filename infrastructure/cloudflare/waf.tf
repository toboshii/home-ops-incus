resource "cloudflare_ruleset" "homelab_country" {
  zone_id     = local.zone_id
  name        = "Homelab country restriction"
  description = "Block homelab traffic from outside the allowed country."
  kind        = "zone"
  phase       = "http_request_firewall_custom"

  rules = [
    {
      action      = "block"
      description = "Block homelab traffic from outside the allowed country"
      expression  = "(http.host in {${join(" ", [for hostname in local.hostnames : jsonencode(hostname)])}} and ip.src.country ne \"${local.allowed_country}\")"
      ref         = "block_foreign_homelab_traffic"
    },
  ]
}
