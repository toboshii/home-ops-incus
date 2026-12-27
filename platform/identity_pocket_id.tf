resource "incus_instance" "pocket_id" {
  running  = true
  type     = "container"
  name     = "pocket-id"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:pocket-id/pocket-id:v3.4.0@sha256:a8ea109244b62dec1384f70715ba6a9b1a3a155f86c6bcf8792a08915f85611d"

  config = {
    "limits.cpu"                         = "1"
    "limits.memory"                      = "512MiB"
    "environment.APP_URL"                = "https://id.${var.domain}"
    "environment.ENCRYPTION_KEY"         = var.pocket_id_encryption_key
    "environment.STATIC_API_KEY"         = var.pocket_id_api_key
    "environment.TRUST_PROXY"            = local.addresses.traefik
    "environment.ANALYTICS_DISABLED"     = "true"
    "environment.VERSION_CHECK_DISABLED" = "true"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics["pocket-id"]
  }

  device {
    name = "data"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.pocket_id.name
      path   = "/app/data"
    }
  }
}

resource "incus_storage_volume" "pocket_id" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "pocket-id"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "65532"
    "initial.gid"        = "65532"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
