locals {
  sonarr_image = "ghcr:home-operations/sonarr:5.0.0.3250@sha256:9a52797ff6fab7948b1b36bb11873d118b48484100d7f8e512f71db742965fcf"
}

resource "incus_instance" "sonarr" {
  running  = true
  type     = "container"
  name     = "sonarr"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = local.sonarr_image

  config = {
    "boot.autorestart"                      = "true"
    "limits.cpu"                            = "2"
    "limits.memory"                         = "1GiB"
    "oci.uid"                               = "5600"
    "oci.gid"                               = "5600"
    "raw.idmap"                             = "both 5600 5600"
    "environment.SONARR__APP__INSTANCENAME" = "Sonarr"
    "environment.SONARR__AUTH__APIKEY"      = var.sonarr_api_key
    "environment.SONARR__AUTH__METHOD"      = "External"
    "environment.SONARR__LOG__DBENABLED"    = "False"
    "environment.SONARR__UPDATE__MECHANISM" = "External"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.sonarr
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.sonarr.name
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

resource "incus_storage_volume" "sonarr" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "sonarr"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "5600"
    "initial.gid"        = "5600"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}

resource "incus_instance" "sonarr_anime" {
  running  = true
  type     = "container"
  name     = "sonarr-anime"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = local.sonarr_image

  config = {
    "boot.autorestart"                      = "true"
    "limits.cpu"                            = "2"
    "limits.memory"                         = "1GiB"
    "oci.uid"                               = "5600"
    "oci.gid"                               = "5600"
    "raw.idmap"                             = "both 5600 5600"
    "environment.SONARR__APP__INSTANCENAME" = "Sonarr Anime"
    "environment.SONARR__AUTH__APIKEY"      = var.sonarr_anime_api_key
    "environment.SONARR__AUTH__METHOD"      = "External"
    "environment.SONARR__LOG__DBENABLED"    = "False"
    "environment.SONARR__UPDATE__MECHANISM" = "External"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics["sonarr-anime"]
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.sonarr_anime.name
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

resource "incus_storage_volume" "sonarr_anime" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "sonarr-anime"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "5600"
    "initial.gid"        = "5600"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }
}
