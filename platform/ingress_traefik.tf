resource "incus_instance" "traefik" {
  running  = true
  type     = "container"
  name     = "traefik"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "docker:library/traefik:v3.8@sha256:1701c98c915dcfb1e7b38d2aac9b0ac9e0383c7f6fbc5a41bea5a8b5bef183ec"

  config = {
    "limits.cpu"                   = "2"
    "limits.memory"                = "512MiB"
    "environment.CF_DNS_API_TOKEN" = var.traefik_cf_dns_api_token
    "oci.gid"                      = "984"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.traefik
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool     = local.pool
      source   = incus_storage_volume.traefik_config.name
      path     = "/etc/traefik"
      readonly = "true"
    }
  }

  device {
    name = "data"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.traefik.name
      path   = "/letsencrypt"
    }
  }

}

resource "incus_storage_volume" "traefik" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "traefik"
  project = local.project
  pool    = local.pool

  config = {
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}

resource "incus_storage_volume" "traefik_config" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "traefik-config"
  project = local.project
  pool    = local.pool

  dynamic "file" {
    for_each = toset(["traefik.yml", "routes.yml"])

    content {
      target_path = "/${file.value}"
      content     = replace(file("${path.module}/files/traefik/${file.value}"), "example.com", var.domain)
      mode        = "0644"
    }
  }
}

# Incus allows one forward per address, so Traefik and syslog share baka's.
resource "incus_network_forward" "baka" {
  project        = "default"
  network        = local.nics.traefik.network
  listen_address = local.acl_peers.incus

  ports = [
    {
      description    = "Traefik"
      protocol       = "tcp"
      listen_port    = "443"
      target_port    = "443"
      target_address = local.addresses.traefik
    },
    {
      description    = "Router syslog"
      protocol       = "tcp"
      listen_port    = "1514"
      target_port    = "1514"
      target_address = local.addresses.alloy
    },
    {
      description    = "Deco syslog"
      protocol       = "udp"
      listen_port    = "1514"
      target_port    = "1514"
      target_address = local.addresses.alloy
    },
  ]
}
