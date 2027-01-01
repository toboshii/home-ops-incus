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
    "restricted.devices.gpu"          = "allow"
    "restricted.idmap.uid"            = "5600"
    "restricted.idmap.gid"            = "5600" # fifty6k
    "restricted.devices.nic"          = "managed"
    "restricted.networks.access"      = "${incus_network.homelab.name},${incus_network.vpn.name}"
    "restricted.backups"              = "allow" # homeops-deploy exports volumes before it deletes them.
    "restricted.snapshots"            = "allow"
    "restricted.storage-pools.access" = "${incus_storage_pool.data.name},${incus_storage_pool.bulk.name},${incus_storage_pool.local.name}"
  }

  lifecycle {
    prevent_destroy = true
  }
}
