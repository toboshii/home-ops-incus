resource "incus_instance" "jellyfin" {
  running  = true
  type     = "container"
  name     = "jellyfin"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:jellyfin/jellyfin:12.4@sha256:fea863d0cd9ec445985d9c75fc6ed64e38a1d2766cf0c250a33d553f4fc1b771"

  config = {
    "boot.autorestart"                        = "true"
    "limits.cpu"                              = "4"
    "limits.memory"                           = "4GiB"
    "oci.uid"                                 = "5600"
    "oci.gid"                                 = "5600"
    "raw.idmap"                               = "both 5600 5600"
    "environment.JELLYFIN_CACHE_DIR"          = "/tmp/jellyfin-cache"
    "environment.XDG_CACHE_HOME"              = "/tmp/jellyfin-cache"
    "environment.JELLYFIN_PublishedServerUrl" = "https://jellyfin.${var.domain}"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.jellyfin
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.jellyfin.name
      path   = "/config"
    }
  }

  device {
    name = "media"
    type = "disk"
    properties = {
      source   = "/tank/share/media/video"
      path     = "/media/video"
      readonly = "true"
    }
  }

  device {
    name = "gpu"
    type = "gpu"
    properties = {
      gputype = "physical"
      gid     = "5600"
      mode    = "0660"
    }
  }
}

resource "incus_storage_volume" "jellyfin" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "jellyfin"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "5600"
    "initial.gid"        = "5600"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
