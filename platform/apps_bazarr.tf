resource "incus_instance" "bazarr" {
  running  = true
  type     = "container"
  name     = "bazarr"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:home-operations/bazarr:1.6.3@sha256:5afbb62d26aab61e98f0e238176d0d0e06618c17f48e02a7c201262de2bfe1a9"

  config = {
    "boot.autorestart"         = "true"
    "limits.cpu"               = "2"
    "limits.memory"            = "512MiB"
    "oci.uid"                  = "5600"
    "oci.gid"                  = "5600"
    "raw.idmap"                = "both 5600 5600"
    "environment.BAZARR__PORT" = "6767"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.bazarr
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.bazarr.name
      path   = "/config"
    }
  }

  device {
    name = "media"
    type = "disk"
    properties = {
      source = "/tank/share/media/video"
      path   = "/media/video"
    }
  }
}

resource "incus_storage_volume" "bazarr" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "bazarr"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "5600"
    "initial.gid"        = "5600"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
