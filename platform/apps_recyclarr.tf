resource "incus_instance" "recyclarr" {
  running  = true
  type     = "container"
  name     = "recyclarr"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:recyclarr/recyclarr:9.3.0@sha256:a6fc5ce8b9597e05d525520812dfc9fad6e589929fc63de714ed3336894601eb"

  config = {
    "boot.autorestart"                 = "true"
    "limits.cpu"                       = "1"
    "limits.memory"                    = "512MiB"
    "oci.uid"                          = "1000"
    "oci.gid"                          = "1000"
    "environment.RECYCLARR_CONFIG_DIR" = "/config"
    "environment.RECYCLARR_DATA_DIR"   = "/data"
    "environment.RECYCLARR_STATE_DIR"  = "/data/state"
    "environment.RECYCLARR_API_KEY"    = var.recyclarr_api_key
    "environment.RADARR_API_KEY"       = var.radarr_api_key
    "environment.SONARR_API_KEY"       = var.sonarr_api_key
    "environment.SONARR_ANIME_API_KEY" = var.sonarr_anime_api_key
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.recyclarr
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool     = local.pool
      source   = incus_storage_volume.recyclarr_config.name
      path     = "/config"
      readonly = "true"
    }
  }

  device {
    name = "data"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.recyclarr.name
      path   = "/data"
    }
  }
}

resource "incus_storage_volume" "recyclarr" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "recyclarr"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "1000"
    "initial.gid"        = "1000"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}

resource "incus_storage_volume" "recyclarr_config" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "recyclarr-config"
  project = local.project
  pool    = local.pool

  dynamic "file" {
    for_each = toset(["settings.yml", "recyclarr.yml"])

    content {
      target_path = "/${file.value}"
      content     = file("${path.module}/files/recyclarr/${file.value}")
      mode        = "0644"
    }
  }
}
