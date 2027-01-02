resource "incus_instance" "silo" {
  depends_on = [incus_instance.postgres, incus_instance.valkey]

  running  = true
  type     = "container"
  name     = "silo"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:home-operations/silo-server:0.24.4@sha256:4dfaa2527bd5c06436781ee912f0fe8e59e703d83c6d089476b693d1724530ef"

  config = {
    "boot.autorestart"                       = "true"
    "limits.cpu"                             = "4"
    "limits.memory"                          = "4GiB"
    "oci.uid"                                = "5600"
    "oci.gid"                                = "5600"
    "raw.idmap"                              = "both 5600 5600"
    "environment.MODE"                       = "integrated"
    "environment.PORT"                       = "8080"
    "environment.DATABASE_URL"               = var.silo_database_url
    "environment.REDIS_URL"                  = "redis://valkey.homelab.internal:6379/2"
    "environment.SECRET_KEY"                 = var.silo_secret_key
    "environment.SILO_PUBLIC_URL"            = "https://silo.${var.domain}"
    "environment.SILO_TRUSTED_PROXIES"       = "${local.addresses.traefik}/32"
    "environment.SILO_HW_ACCEL"              = "vaapi"
    "environment.SILO_HW_DEVICE"             = "/dev/dri/renderD128"
    "environment.SILO_TRANSCODE_DIR"         = "/tmp/silo-transcode"
    "environment.SILO_DOWNLOAD_ARTIFACT_DIR" = "/config/download-artifacts"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.silo
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.silo.name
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

resource "incus_storage_volume" "silo" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "silo"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "5600"
    "initial.gid"        = "5600"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
