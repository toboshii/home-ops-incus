resource "incus_storage_pool" "data" {
  name   = "data"
  driver = "zfs"

  config = {
    source = "ssdtank/incus"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "incus_storage_pool" "bulk" {
  name   = "bulk"
  driver = "zfs"

  config = {
    source = "tank/incus"
  }

  lifecycle {
    prevent_destroy = true
  }
}

resource "incus_storage_pool" "local" {
  name   = "local"
  driver = "zfs"

  config = {
    source = "rpool/incus"
  }

  lifecycle {
    prevent_destroy = true
  }
}

# Keeps downloaded images out of /var, which is snapshotted and replicated to tank.
resource "incus_storage_volume" "images" {
  name    = "images"
  pool    = incus_storage_pool.local.name
  project = "default"

  lifecycle {
    prevent_destroy = true
  }
}
