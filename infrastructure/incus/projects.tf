resource "incus_project" "homelab" {
  name        = "homelab"
  description = "Native Incus platform"

  config = {
    "features.images"                 = "true"
    "features.networks"               = "false"
    "features.profiles"               = "true"
    "features.storage.volumes"        = "true"
    "restricted"                      = "true"
    "restricted.devices.disk"         = "allow"
    "restricted.devices.disk.paths"   = "/tank/share,/tank/documents"
    "restricted.devices.nic"          = "managed"
    "restricted.networks.access"      = incus_network.homelab.name
    "restricted.snapshots"            = "allow"
    "restricted.storage-pools.access" = "${incus_storage_pool.data.name},${incus_storage_pool.bulk.name},${incus_storage_pool.local.name}"
  }

  lifecycle {
    prevent_destroy = true
  }
}
