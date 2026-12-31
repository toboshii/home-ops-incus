resource "incus_instance" "prowlarr" {
  running  = true
  type     = "container"
  name     = "prowlarr"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:home-operations/prowlarr:3.2.1.5871@sha256:7c632a95c5a5d131c7df5a448eb022b7d4c0634836bea2196efae24fbdce16dc"

  config = {
    "boot.autorestart"                        = "true"
    "limits.cpu"                              = "1"
    "limits.memory"                           = "512MiB"
    "oci.uid"                                 = "65534"
    "oci.gid"                                 = "65534"
    "environment.PROWLARR__APP__INSTANCENAME" = "Prowlarr"
    "environment.PROWLARR__AUTH__APIKEY"      = var.prowlarr_api_key
    "environment.PROWLARR__AUTH__METHOD"      = "External"
    "environment.PROWLARR__LOG__DBENABLED"    = "False"
    "environment.PROWLARR__UPDATE__MECHANISM" = "External"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.prowlarr
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.prowlarr.name
      path   = "/config"
    }
  }
}

resource "incus_storage_volume" "prowlarr" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "prowlarr"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "65534"
    "initial.gid"        = "65534"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
