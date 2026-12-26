package incus_restarts

import rego.v1

restarts := {
	"path": "platform/restarts.tf",
	"contents": {"locals": [{
		"restart_instances": ["${incus_instance.app_exporter}", "${incus_instance.listed}"],
		"restart_files": {"listed": "${incus_storage_volume.listed.file}"},
	}]},
}

fixture(kind, name, block) := [restarts, {
	"path": "platform/app.tf",
	"contents": {"resource": {kind: {name: [block]}}},
}]

test_listed if {
	count(deny) == 0 with input as fixture("incus_instance", "listed", {})
	count(deny) == 0 with input as fixture("incus_storage_volume", "listed", {"file": [{}]})
}

test_exempt if {
	count(deny) == 0 with input as fixture("incus_instance", "netops_deploy", {})
}

test_volume_without_files if {
	count(deny) == 0 with input as fixture("incus_storage_volume", "app", {})
}

test_missing if {
	count(deny) == 1 with input as fixture("incus_instance", "app", {})
	count(deny) == 1 with input as fixture("incus_storage_volume", "app", {"file": [{}]})
	count(deny) == 1 with input as fixture("incus_storage_volume", "app", {"dynamic": {"file": [{}]}})
}
