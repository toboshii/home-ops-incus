package incus_restarts

import data.incus_config
import rego.v1

# netops-deploy reads its files on every run, and a restart kills a running deploy.
exempt := {
	"incus_instance.netops_deploy",
	"incus_storage_volume.netops_deploy_config",
	"incus_storage_volume.netops_deploy_secrets",
}

deny contains msg if {
	some file in incus_config.files
	some name, _ in object.get(file.contents, ["resource", "incus_instance"], {})
	address := sprintf("incus_instance.%s", [name])
	not handled(address)
	msg := sprintf("%s: %s must be listed in restarts.tf", [file.path, address])
}

deny contains msg if {
	some file in incus_config.files
	some name, blocks in object.get(file.contents, ["resource", "incus_storage_volume"], {})
	some block in blocks
	has_files(block)
	address := sprintf("incus_storage_volume.%s", [name])
	not handled(address)
	msg := sprintf("%s: %s must be listed in restarts.tf", [file.path, address])
}

has_files(block) if block.file

has_files(block) if block.dynamic.file

handled(address) if address in exempt

handled(address) if {
	some file in incus_config.files
	endswith(file.path, "restarts.tf")
	some block in file.contents.locals
	some key in ["restart_instances", "restart_files"]
	regex.match(sprintf(`\b%s\b`, [address]), json.marshal(block[key]))
}
