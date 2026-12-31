# Set Temporary Download Folder to /media/inbox/usenet/incomplete and Completed Download Folder to /media/inbox/usenet/complete in the web UI.
resource "incus_instance" "sabnzbd" {
  running  = true
  type     = "container"
  name     = "sabnzbd"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:home-operations/sabnzbd:5.2.1@sha256:54aabb92a5d9c403bbe63ec1f6932826bf327331014a0fda86dd7acd7513b628"

  config = {
    "boot.autorestart"                            = "true"
    "limits.cpu"                                  = "4"
    "limits.memory"                               = "2GiB"
    "oci.uid"                                     = "5600"
    "oci.gid"                                     = "5600"
    "raw.idmap"                                   = "both 5600 5600"
    "environment.SABNZBD__ADDRESS"                = "0.0.0.0"
    "environment.SABNZBD__PORT"                   = "8080"
    "environment.SABNZBD__API_KEY"                = var.sabnzbd_api_key
    "environment.SABNZBD__NZB_KEY"                = var.sabnzbd_nzb_key
    "environment.SABNZBD__HOST_WHITELIST_ENTRIES" = "sabnzbd.${var.domain}, sabnzbd.homelab.internal"
    "environment.SABNZBD__LOCAL_RANGES_ENTRIES"   = "10.20.0.0/24, 10.30.0.0/24, 10.100.0.0/24, 100.64.0.0/10"
    "environment.SABNZBD__VERIFY_XFF_HEADER"      = "1"
    "environment.SABNZBD__XFF_TRUSTED_HOSTS"      = local.addresses.traefik
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.sabnzbd
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.sabnzbd.name
      path   = "/config"
    }
  }

  device {
    name = "downloads"
    type = "disk"
    properties = {
      source = "/tank/share/media/inbox/usenet"
      path   = "/media/inbox/usenet"
    }
  }
}

resource "incus_storage_volume" "sabnzbd" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "sabnzbd"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "5600"
    "initial.gid"        = "5600"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
