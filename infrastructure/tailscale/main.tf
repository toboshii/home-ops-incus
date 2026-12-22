resource "tailscale_acl" "tailnet" {
  acl = jsonencode({
    grants = [
      # Allow all connections.
      {
        src = ["*"]
        dst = ["*"]
        ip  = ["*"]
      },
    ]

    ssh = [
      # Members can SSH into their own devices in check mode.
      {
        action = "check"
        src    = ["autogroup:member"]
        dst    = ["autogroup:self"]
        users  = ["autogroup:nonroot", "root"]
      },
    ]

    tagOwners = {
      "tag:server" = []
      "tag:komodo" = []
      "tag:incus"  = ["autogroup:owner", "autogroup:admin"]
    }

    # baka advertises its own address so tailnet clients reach Traefik through it.
    autoApprovers = {
      routes = {
        "192.168.68.5/32" = ["tag:incus"]
      }
    }

    nodeAttrs = [
      {
        target = ["autogroup:member"]
        attr   = ["funnel"]
      },
      {
        target = ["100.96.201.28"]
        attr   = ["funnel"]
      },
      {
        target = ["100.98.167.28", "100.118.147.86", "100.125.141.21", "100.100.119.119"]
        attr   = ["mullvad"]
      },
    ]
  })
}

resource "tailscale_tailnet_settings" "tailnet" {
  https_enabled = true
}

# Tailnet clients resolve the homelab domain through CoreDNS on baka and skip the tunnel.
resource "tailscale_dns_split_nameservers" "homelab" {
  domain      = var.domain
  nameservers = ["192.168.68.5"]
}
