# Mullvad gateway for the vpn network.
resource "incus_instance" "tailscale" {
  running  = true
  type     = "container"
  name     = "tailscale"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:tailscale/tailscale:v1.106.6@sha256:b6f00ab1c0a8423591e587847c58ac21f64c043fc644a161a7f85791dbd94f45"

  config = {
    "boot.autorestart"                   = "true"
    "limits.cpu"                         = "2"
    "limits.memory"                      = "512MiB"
    "oci.entrypoint"                     = "/bin/sh /etc/tailscale/run"
    "environment.QBITTORRENT_ADDRESS"    = split("/", local.vpn_nics.qbittorrent["ipv4.address"])[0]
    "environment.TS_DEBUG_FIREWALL_MODE" = "nftables"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.tailscale
  }

  device {
    name       = "eth1"
    type       = "nic"
    properties = local.vpn_nics.tailscale
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool     = local.pool
      source   = incus_storage_volume.tailscale_config.name
      path     = "/etc/tailscale"
      readonly = "true"
    }
  }

  device {
    name = "data"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.tailscale.name
      path   = "/var/lib/tailscale"
    }
  }
}

resource "incus_storage_volume" "tailscale_config" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "tailscale-config"
  project = local.project
  pool    = local.pool

  file {
    target_path = "/run"
    content     = file("${path.module}/files/tailscale/run")
    mode        = "0755"
  }

  file {
    target_path = "/tailscaled.json"
    content = jsonencode({
      version = "alpha0"
      # Only used for the first login.
      authKey   = var.tailscale_vpn_auth_key
      hostname  = "homelab-vpn"
      acceptDNS = "false"
      # us-chi-wg-305. List the others with `tailscale exit-node list`.
      exitNode                   = "100.74.161.89"
      allowLANWhileUsingExitNode = "true"
    })
    mode = "0400"
  }
}

# Node identity.
resource "incus_storage_volume" "tailscale" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "tailscale"
  project = local.project
  pool    = local.pool
}
