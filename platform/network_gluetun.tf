# AirVPN gateway for the vpn network.
resource "incus_instance" "gluetun" {
  running  = true
  type     = "container"
  name     = "gluetun"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:qdm12/gluetun:v3.41.4@sha256:b395fc6795b153dbbbee49e30a44b3684dc111e924d4ccdf0b48d9c42a40a3f6"

  config = {
    "boot.autorestart" = "true"
    "limits.cpu"       = "2"
    "limits.memory"    = "512MiB"
    # Gluetun cannot write the resolv.conf that Incus mounts. These resolvers are reached through the tunnel.
    "oci.dns.nameservers"             = "9.9.9.9,1.1.1.1"
    "environment.DNS_KEEP_NAMESERVER" = "on"
    "environment.DNS_SERVER"          = "off"
    # Until Gluetun sets its firewall, the IP filtering on eth0 stops packets from the vpn network.
    "linux.sysctl.net.ipv4.ip_forward"    = "1"
    "environment.VPN_SERVICE_PROVIDER"    = "airvpn"
    "environment.VPN_TYPE"                = "wireguard"
    "environment.WIREGUARD_PRIVATE_KEY"   = var.airvpn_private_key
    "environment.WIREGUARD_PRESHARED_KEY" = var.airvpn_preshared_key
    "environment.WIREGUARD_ADDRESSES"     = var.airvpn_address
    "environment.SERVER_CITIES"           = "Chicago Illinois"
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
      path     = "/iptables"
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
    target_path = "/post-rules.txt"
    content = templatefile("${path.module}/files/gluetun/post-rules.txt", {
      forwarded_port = var.airvpn_forwarded_port
      qbittorrent    = split("/", local.vpn_nics.qbittorrent["ipv4.address"])[0]
      webui_clients = [
        local.addresses.traefik,
        local.addresses.radarr,
        local.addresses.sonarr,
        local.addresses["sonarr-anime"],
      ]
    })
    mode = "0400"
  }
}
