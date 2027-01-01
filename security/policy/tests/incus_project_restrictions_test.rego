package incus_project

import rego.v1

test_restricted_workload if {
	block := {"project": "homelab", "config": {"security.privileged": "false"}}
	restricted_workload("incus_instance", block)
	not restricted_workload("incus_instance", object.union(block, {"project": "default"}))
	not restricted_workload("incus_instance", object.union(block, {"config": {"security.privileged": "true"}}))
	not restricted_workload("incus_instance", object.union(block, {"config": {"raw.lxc": "example"}}))
	not restricted_workload("incus_instance", object.union(block, {"config": "${var.config}"}))
}

test_merged_local_config_checked_for_all_operands if {
	fixture := [{"contents": {"locals": [{"common": {"limits.cpu": "1"}, "app": {"limits.memory": "512MiB"}, "unsafe": {"raw.lxc": "example"}}]}}]
	safe_config("${merge(local.common, local.app)}") with input as fixture
	not safe_config("${merge(local.common, local.unsafe)}") with input as fixture
	not safe_config("${merge(local.common, local.missing)}") with input as fixture
	not safe_config("${merge(local.common, var.unknown)}") with input as fixture
}

test_project_must_block_lowlevel_and_privileged_config if {
	config := {
		"features.profiles": "true",
		"restricted": "true",
		"restricted.devices.disk": "managed",
		"restricted.devices.nic": "managed",
		"restricted.networks.access": "homelab",
		"restricted.storage-pools.access": "data",
	}
	restricted_project([{"name": "homelab", "config": config}])
	every key in {"restricted.containers.lowlevel", "restricted.virtual-machines.lowlevel", "restricted.containers.privilege", "restricted.devices.proxy"} {
		not restricted_project([{"name": "homelab", "config": object.union(config, {key: "allow"})}])
	}
}

test_block_unmanaged_devices if {
	not safe_device("incus_instance", {"type": "disk", "properties": {"pool": "data", "source": "/host/data"}})
	not safe_device("incus_instance", {"type": "proxy", "properties": {}})
	not safe_device("incus_profile", {"type": "nic", "properties": {}})
	safe_device("incus_instance", {"type": "disk", "properties": {"pool": "data", "source": "app-data"}})
	safe_device("incus_instance", {"type": "disk", "properties": {"source": "/tank/share", "path": "/share"}})
	safe_device("incus_instance", {"type": "disk", "properties": {"source": "/tank/share/media", "path": "/media"}})
	safe_device("incus_instance", {"type": "disk", "properties": {"source": "/tank/share/media/inbox/usenet", "path": "/media/inbox/usenet"}})
	safe_device("incus_instance", {"type": "disk", "properties": {"source": "/tank/share/media/video", "path": "/media/video"}})
	not safe_device("incus_instance", {"type": "disk", "properties": {"source": "/etc", "path": "/etc"}})
	not safe_device("incus_instance", {"type": "disk", "properties": {"source": "/tank/share/../../etc", "path": "/x"}})
	safe_device("incus_instance", {"type": "gpu", "properties": {"gputype": "physical", "gid": "5600", "mode": "0660"}})
	not safe_device("incus_instance", {"type": "gpu", "properties": {"gputype": "sriov"}})
	not safe_device("incus_profile", {"type": "gpu", "properties": {"gputype": "physical"}})
}

test_project_host_disks_limited_to_nas_paths if {
	config := {
		"features.profiles": "true",
		"restricted": "true",
		"restricted.devices.disk": "allow",
		"restricted.devices.disk.paths": "/tank/share,/tank/documents",
		"restricted.devices.nic": "managed",
		"restricted.networks.access": "homelab",
		"restricted.storage-pools.access": "data",
	}
	restricted_project([{"name": "homelab", "config": config}])
	not restricted_project([{"name": "homelab", "config": object.union(config, {"restricted.devices.disk.paths": "/tank/share,/"})}])
	not restricted_project([{"name": "homelab", "config": object.union(config, {"restricted.devices.disk.paths": ""})}])
	not restricted_project([{"name": "homelab", "config": object.remove(config, ["restricted.devices.disk.paths"])}])
}

test_project_pools_limited_to_known_pools if {
	fixture := [{"contents": {"resource": {"incus_storage_pool": {
		"data": [{"name": "data"}],
		"bulk": [{"name": "bulk"}],
		"local": [{"name": "local"}],
		"other": [{"name": "other"}],
	}}}}]
	restricted_pools("${incus_storage_pool.data.name},${incus_storage_pool.bulk.name},${incus_storage_pool.local.name}") with input as fixture
	not restricted_pools("${incus_storage_pool.bulk.name}") with input as fixture
	not restricted_pools("${incus_storage_pool.data.name},${incus_storage_pool.other.name}") with input as fixture
}

test_idmap_limited_to_nas_owner if {
	safe_config({"raw.idmap": "both 5600 5600"})
	not safe_config({"raw.idmap": "both 0 0"})
	not safe_config({"raw.lxc": "both 5600 5600"})
	restricted_idmap({"restricted.idmap.uid": "5600", "restricted.idmap.gid": "5600"})
	not restricted_idmap({"restricted.idmap.uid": "0-65535"})
}

test_project_networks_limited_to_known_networks if {
	restricted_networks("homelab,vpn")
	not restricted_networks("homelab,other")
	not restricted_networks("")
}
