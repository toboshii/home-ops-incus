# AirVPN gateway for the vpn network.
resource "incus_instance" "gluetun" {
  running  = true
  type     = "container"
  name     = "gluetun"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:qdm12/gluetun:v3.41.4@sha256:b395fc6795b153dbbbee49e30a44b3684dc111e924d4ccdf0b48d9c42a40a3f6"

  config = {
    "boot.autorestart"                    = "true"
    "limits.cpu"                          = "2"
    "limits.memory"                       = "512MiB"
    "oci.entrypoint"                      = "/bin/sh /etc/gluetun/run"
    "environment.VPN_SERVICE_PROVIDER"    = "airvpn"
    "environment.VPN_TYPE"                = "wireguard"
    "environment.WIREGUARD_PRIVATE_KEY"   = var.airvpn_private_key
    "environment.WIREGUARD_PRESHARED_KEY" = var.airvpn_preshared_key
    "environment.WIREGUARD_ADDRESSES"     = var.airvpn_address
    "environment.SERVER_CITIES"           = "Chicago Illinois"
    "environment.FORWARDED_PORT"          = var.airvpn_forwarded_port
    "environment.QBITTORRENT_ADDRESS"     = split("/", local.vpn_nics.qbittorrent["ipv4.address"])[0]
    "environment.TRAEFIK_ADDRESS"         = local.addresses.traefik
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.gluetun
  }

  device {
    name       = "eth1"
    type       = "nic"
    properties = local.vpn_nics.gluetun
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool     = local.pool
      source   = incus_storage_volume.gluetun_config.name
      path     = "/etc/gluetun"
      readonly = "true"
    }
  }
}

resource "incus_storage_volume" "gluetun_config" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "gluetun-config"
  project = local.project
  pool    = local.pool

  file {
    target_path = "/run"
    content     = file("${path.module}/files/gluetun/run")
    mode        = "0755"
  }
}
