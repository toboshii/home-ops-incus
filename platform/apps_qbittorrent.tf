# Set the default save path to /media/inbox/torrents in the web UI, which Tinyauth protects.
resource "incus_instance" "qbittorrent" {
  running  = true
  type     = "container"
  name     = "qbittorrent"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:home-operations/qbittorrent:5.3.2@sha256:521b3d7d413eef94113ae9fde15c7589fc83480754a279d2da87d45b4d8b53f3"

  # 5600 is fifty6k on baka, the owner of the NAS datasets.
  config = {
    "boot.autorestart"                = "true"
    "limits.cpu"                      = "4"
    "limits.memory"                   = "2GiB"
    "oci.uid"                         = "5600"
    "oci.gid"                         = "5600"
    "oci.dns.nameservers"             = "9.9.9.9,1.1.1.1"
    "raw.idmap"                       = "both 5600 5600"
    "environment.QBT_TORRENTING_PORT" = var.airvpn_forwarded_port
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.vpn_nics.qbittorrent
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.qbittorrent.name
      path   = "/config"
    }
  }

  device {
    name = "downloads"
    type = "disk"
    properties = {
      source = "/tank/share/media/inbox/torrents"
      path   = "/media/inbox/torrents"
    }
  }
}

resource "incus_storage_volume" "qbittorrent" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "qbittorrent"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "5600"
    "initial.gid"        = "5600"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
