locals {
  acl_peers = merge(local.addresses, local.acl_external_peers)

  acl_external_peers = {
    internet       = local.internet
    host           = cidrhost(local.subnet, 1)
    incus          = "10.20.0.10"
    router         = "10.20.0.1"
    lan            = "10.20.0.0/24"
    clients        = "10.30.0.0/24"
    deco_main      = "10.30.0.11"
    deco_relay     = "10.30.0.12"
    tailnet        = "100.64.0.0/10"
    cloudflare_dns = "1.1.1.1"
    quad9_dns      = "9.9.9.9"
  }

  acl_connections = [
    # Disabled while only the network stack runs; restore with the files in platform/disabled/.
    # Alloy
    { from = "alloy", to = "incus", port = "8443" },
    { from = "alloy", to = "host", port = "9100,9134,9633,9700" },
    { from = "alloy", to = "victoriametrics", port = "8428" },
    { from = "alloy", to = "loki", port = "3100" },
    # { from = "alloy", to = "miniflux", port = "8080" },
    { from = "alloy", to = "traefik", port = "8082" },
    { from = "alloy", to = "grafana", port = "3000" },
    { from = "alloy", to = "postgres-exporter", port = "9187" },
    { from = "alloy", to = "valkey-exporter", port = "9121" },
    { from = "alloy", to = "cloudflared", port = "2000" },
    { from = "alloy", to = "recyclarr", port = "7983" },
    { from = "alloy", to = "traefik", port = "443" },
    { from = "alloy", to = "router", port = "9101" },
    { from = "alloy", to = "deco_main", port = "9101" },
    { from = "alloy", to = "deco_relay", port = "9101" },
    { from = "alloy", to = "router", port = "53", protocol = "udp" },
    { from = "alloy", to = "cloudflare_dns", port = "53", protocol = "udp" },
    { from = "alloy", to = "cloudflare_dns", protocol = "icmp4" },
    { from = "alloy", to = "quad9_dns", protocol = "icmp4" },
    { from = "router", to = "alloy", port = "1514" },
    { from = "deco_main", to = "alloy", port = "1514", protocol = "udp" },
    { from = "deco_relay", to = "alloy", port = "1514", protocol = "udp" },

    # Backup
    # Disabled until the Hetzner Storage Box is set up.
    # { from = "borgmatic", to = "postgres", port = "5432" },
    # { from = "borgmatic", to = "loki", port = "3100" },
    # { from = "borgmatic", to = "internet", port = "23,80,443" },

    # Cloudflared
    { from = "cloudflared", to = "traefik", port = "443" },
    { from = "cloudflared", to = "internet", port = "443,7844" },
    { from = "cloudflared", to = "internet", port = "7844", protocol = "udp" },

    # Grafana
    # { from = "grafana", to = "postgres", port = "5432" },
    { from = "grafana", to = "victoriametrics", port = "8428" },
    { from = "grafana", to = "loki", port = "3100" },
    { from = "grafana", to = "ntfy", port = "8080" },
    # Pocket ID's public address resolves to Traefik inside the lab.
    { from = "grafana", to = "traefik", port = "443" },
    { from = "grafana", to = "internet", port = "443" },

    # Immich
    # { from = "immich", to = "postgres", port = "5432" },
    # { from = "immich", to = "valkey", port = "6379" },
    # { from = "immich", to = "immich-machine-learning", port = "3003" },
    # { from = "immich", to = "traefik", port = "443" },
    # { from = "immich", to = "internet", port = "443" },
    # { from = "immich-machine-learning", to = "internet", port = "443" },

    # Mail Archiver
    # { from = "mail-archiver", to = "postgres", port = "5432" },
    # { from = "mail-archiver", to = "traefik", port = "443" },
    # { from = "mail-archiver", to = "internet", port = "443,993" },

    # Miniflux
    # { from = "miniflux", to = "postgres", port = "5432" },
    # { from = "miniflux", to = "traefik", port = "443" },
    # { from = "miniflux", to = "internet", port = "80,443" },

    # Netops deploy
    { from = "netops-deploy", to = "router", port = "22" },
    { from = "netops-deploy", to = "internet", port = "443" },
    { from = "netops-deploy", to = "ntfy", port = "8080" },

    # Ntfy
    { from = "ntfy", to = "postgres", port = "5432" },
    # Browser push services.
    { from = "ntfy", to = "internet", port = "443" },

    # OpenClaw
    # { from = "openclaw", to = "internet", port = "80,443" },

    # OmniRoute
    # { from = "omniroute", to = "traefik", port = "443" },
    # { from = "omniroute", to = "internet", port = "443" },

    # Paperless
    # { from = "paperless", to = "postgres", port = "5432" },
    # { from = "paperless", to = "valkey", port = "6379" },
    # { from = "paperless", to = "traefik", port = "443" },
    # { from = "paperless", to = "internet", port = "443" },

    # Exporters
    { from = "postgres-exporter", to = "postgres", port = "5432" },
    { from = "valkey-exporter", to = "valkey", port = "6379" },

    # Gluetun: AirVPN's WireGuard port. Everything else goes through the tunnel.
    { from = "gluetun", to = "internet", port = "1637", protocol = "udp" },

    # Radarr
    { from = "radarr", to = "gluetun", port = "8080" },
    { from = "radarr", to = "sabnzbd", port = "8080" },
    { from = "radarr", to = "prowlarr", port = "9696" },
    { from = "radarr", to = "ntfy", port = "8080" },
    { from = "radarr", to = "internet", port = "80,443" },

    # Sonarr
    { from = "sonarr", to = "gluetun", port = "8080" },
    { from = "sonarr", to = "sabnzbd", port = "8080" },
    { from = "sonarr", to = "prowlarr", port = "9696" },
    { from = "sonarr", to = "ntfy", port = "8080" },
    { from = "sonarr", to = "internet", port = "80,443" },

    # Sonarr Anime
    { from = "sonarr-anime", to = "gluetun", port = "8080" },
    { from = "sonarr-anime", to = "sabnzbd", port = "8080" },
    { from = "sonarr-anime", to = "prowlarr", port = "9696" },
    { from = "sonarr-anime", to = "ntfy", port = "8080" },
    { from = "sonarr-anime", to = "internet", port = "80,443" },

    # Prowlarr
    { from = "prowlarr", to = "radarr", port = "7878" },
    { from = "prowlarr", to = "sonarr", port = "8989" },
    { from = "prowlarr", to = "sonarr-anime", port = "8989" },
    { from = "prowlarr", to = "internet", port = "80,443" },

    # Bazarr
    { from = "bazarr", to = "radarr", port = "7878" },
    { from = "bazarr", to = "sonarr", port = "8989" },
    { from = "bazarr", to = "sonarr-anime", port = "8989" },
    { from = "bazarr", to = "internet", port = "80,443" },

    # SABnzbd
    { from = "sabnzbd", to = "internet", port = "443,563" },

    # Recyclarr
    { from = "recyclarr", to = "radarr", port = "7878" },
    { from = "recyclarr", to = "sonarr", port = "8989" },
    { from = "recyclarr", to = "sonarr-anime", port = "8989" },
    { from = "recyclarr", to = "internet", port = "443" },

    # Jellyfin
    { from = "jellyfin", to = "internet", port = "80,443" },

    # Silo
    { from = "silo", to = "postgres", port = "5432" },
    { from = "silo", to = "valkey", port = "6379" },
    { from = "silo", to = "internet", port = "80,443" },

    # Seerr
    { from = "seerr", to = "jellyfin", port = "8096" },
    { from = "seerr", to = "radarr", port = "7878" },
    { from = "seerr", to = "sonarr", port = "8989" },
    { from = "seerr", to = "sonarr-anime", port = "8989" },
    { from = "seerr", to = "ntfy", port = "8080" },
    { from = "seerr", to = "internet", port = "80,443" },

    # Tinyauth
    { from = "tinyauth", to = "traefik", port = "443" },

    # Traefik
    # { from = "traefik", to = "miniflux", port = "8080" },
    { from = "traefik", to = "pocket-id", port = "1411" },
    { from = "traefik", to = "tinyauth", port = "3000" },
    # { from = "traefik", to = "immich", port = "2283" },
    # { from = "traefik", to = "vaultwarden", port = "80" },
    { from = "traefik", to = "ntfy", port = "8080" },
    # { from = "traefik", to = "paperless", port = "8000" },
    # { from = "traefik", to = "mail-archiver", port = "5000" },
    # { from = "traefik", to = "openclaw", port = "18789" },
    # { from = "traefik", to = "omniroute", port = "20128" },
    { from = "traefik", to = "grafana", port = "3000" },
    # { from = "traefik", to = "loki", port = "3100" },
    { from = "traefik", to = "internet", port = "443" },
    # ACME checks TXT records directly against authoritative nameservers.
    { from = "traefik", to = "internet", port = "53", protocol = "udp" },
    { from = "traefik", to = "internet", port = "53" },

    # Vaultwarden
    # { from = "vaultwarden", to = "postgres", port = "5432" },
    # { from = "vaultwarden", to = "traefik", port = "443" },
    # { from = "vaultwarden", to = "internet", port = "443" },

    # Host
    { from = "host", to = "traefik", port = "443" },
    { from = "traefik", to = "whoami", port = "80" },
    # Forwarded to qBittorrent.
    { from = "traefik", to = "gluetun", port = "8080" },
    { from = "traefik", to = "radarr", port = "7878" },
    { from = "traefik", to = "sonarr", port = "8989" },
    { from = "traefik", to = "sonarr-anime", port = "8989" },
    { from = "traefik", to = "prowlarr", port = "9696" },
    { from = "traefik", to = "bazarr", port = "6767" },
    { from = "traefik", to = "sabnzbd", port = "8080" },
    { from = "traefik", to = "jellyfin", port = "8096" },
    { from = "traefik", to = "silo", port = "8080" },
    { from = "traefik", to = "seerr", port = "5055" },
    { from = "lan", to = "traefik", port = "443" },
    { from = "clients", to = "traefik", port = "443" },
    { from = "tailnet", to = "traefik", port = "443" },
    { from = "host", to = "loki", port = "3100" },
    { from = "host", to = "ntfy", port = "8080" },
  ]
}

resource "incus_network_acl" "service" {
  for_each = local.services

  project = "default"
  name    = "homelab-${each.key}"

  # The provider returns null, not an empty set, for directions without rules.
  ingress = length([for rule in local.acl_connections : rule if rule.to == each.key && try(rule.ingress, true)]) == 0 ? null : [
    for rule in local.acl_connections : {
      action           = "allow"
      state            = "enabled"
      source           = local.acl_peers[rule.from]
      protocol         = try(rule.protocol, "tcp")
      destination_port = try(rule.port, null)
    } if rule.to == each.key && try(rule.ingress, true)
  ]

  egress = length([for rule in local.acl_connections : rule if rule.from == each.key]) == 0 ? null : [
    for rule in local.acl_connections : {
      action           = "allow"
      state            = "enabled"
      destination      = local.acl_peers[rule.to]
      protocol         = try(rule.protocol, "tcp")
      destination_port = try(rule.port, null)
    } if rule.from == each.key
  ]
}
