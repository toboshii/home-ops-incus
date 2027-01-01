resource "incus_instance" "seerr" {
  running  = true
  type     = "container"
  name     = "seerr"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:seerr-team/seerr:v3.5.2@sha256:aadee014b40e28cf9aa4928bc9d1183a6eb08f8c44d543cddc9efdcb16549be2"

  config = {
    "boot.autorestart" = "true"
    "limits.cpu"       = "2"
    "limits.memory"    = "1GiB"
    "oci.uid"          = "1000"
    "oci.gid"          = "1000"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.seerr
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.seerr.name
      path   = "/app/config"
    }
  }
}

resource "incus_storage_volume" "seerr" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "seerr"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "1000"
    "initial.gid"        = "1000"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
