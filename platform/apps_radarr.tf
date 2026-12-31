resource "incus_instance" "radarr" {
  running  = true
  type     = "container"
  name     = "radarr"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:home-operations/radarr:7.2.0.11156@sha256:fdb20f9fc00c36a098ba237c1d21e296e1234c8754ce07d828be164d19040b45"

  config = {
    "boot.autorestart"                      = "true"
    "limits.cpu"                            = "2"
    "limits.memory"                         = "1GiB"
    "oci.uid"                               = "5600"
    "oci.gid"                               = "5600"
    "raw.idmap"                             = "both 5600 5600"
    "environment.RADARR__APP__INSTANCENAME" = "Radarr"
    "environment.RADARR__AUTH__APIKEY"      = var.radarr_api_key
    "environment.RADARR__AUTH__METHOD"      = "External"
    "environment.RADARR__LOG__DBENABLED"    = "False"
    "environment.RADARR__UPDATE__MECHANISM" = "External"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.radarr
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.radarr.name
      path   = "/config"
    }
  }

  device {
    name = "media"
    type = "disk"
    properties = {
      source = "/tank/share/media"
      path   = "/media"
    }
  }
}

resource "incus_storage_volume" "radarr" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "radarr"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "5600"
    "initial.gid"        = "5600"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
