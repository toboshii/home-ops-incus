resource "tailscale_acl" "tailnet" {
  acl = jsonencode({
    grants = [
      # Everything except the router. Grants cannot exclude, so new tags and subnet routes must be added here.
      {
        src = ["autogroup:member", "tag:server", "tag:komodo", "tag:incus"]
        dst = ["autogroup:member", "tag:server", "tag:komodo", "tag:incus", "10.20.0.10/32", "autogroup:internet"]
        ip  = ["*"]
      },
      # Mullvad gateway for qBittorrent: internet only.
      {
        src = ["tag:vpn"]
        dst = ["autogroup:internet"]
        ip  = ["*"]
      },
      # Router administration: SSH, HTTPS and AdGuard Home.
      {
        src = ["autogroup:owner", "autogroup:admin"]
        dst = ["tag:router"]
        ip  = ["tcp:22", "tcp:443", "tcp:3000"]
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
      "tag:router" = ["autogroup:owner", "autogroup:admin"]
      "tag:vpn"    = ["autogroup:owner", "autogroup:admin"]
    }

    tests = [
      {
        src    = "tag:incus"
        accept = ["tag:server:22", "10.20.0.10:443"]
        deny   = ["tag:router:22", "tag:router:443", "tag:router:3000"]
      },
      {
        src  = "tag:vpn"
        deny = ["tag:server:22", "tag:incus:22", "tag:router:443", "10.20.0.10:443"]
      },
    ]

    # baka advertises its own address so tailnet clients reach Traefik through it.
    autoApprovers = {
      routes = {
        "10.20.0.10/32" = ["tag:incus"]
      }
    }

    nodeAttrs = [
      {
        target = ["autogroup:member"]
        attr   = ["funnel"]
      },
      # GitHub webhooks for homeops-deploy.
      {
        target = ["tag:incus"]
        attr   = ["funnel"]
      },
      {
        target = ["100.96.201.28"]
        attr   = ["funnel"]
      },
      {
        target = ["100.98.167.28", "100.118.147.86", "100.125.141.21", "100.100.119.119", "tag:vpn"]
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
  nameservers = ["10.20.0.10"]
}
