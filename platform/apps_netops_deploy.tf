# Applies merged home-netops changes to the router.
resource "incus_instance" "netops_deploy" {
  running  = true
  type     = "container"
  name     = "netops-deploy"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "docker:nixos/nix:2.36.1@sha256:c6d705b3a31501522d4492c4c136d785618a593ea0f30a6be1cbf3e5d8e0fc90"

  config = {
    "limits.cpu"             = "2"
    "limits.memory"          = "2GiB"
    "oci.entrypoint"         = "/bin/sh /etc/netops-deploy/run"
    "environment.NIX_CONFIG" = "experimental-features = nix-command flakes"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics["netops-deploy"]
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool     = local.pool
      source   = incus_storage_volume.netops_deploy_config.name
      path     = "/etc/netops-deploy"
      readonly = "true"
    }
  }

  device {
    name = "secrets"
    type = "disk"
    properties = {
      pool     = local.pool
      source   = incus_storage_volume.netops_deploy_secrets.name
      path     = "/etc/netops-deploy-secrets"
      readonly = "true"
    }
  }

  device {
    name = "state"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.netops_deploy_state.name
      path   = "/var/lib/netops-deploy"
    }
  }
}

resource "incus_storage_volume" "netops_deploy_config" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "netops-deploy-config"
  project = local.project
  pool    = local.pool

  dynamic "file" {
    for_each = {
      "deploy"      = "0755"
      "known_hosts" = "0644"
      "run"         = "0755"
    }
    content {
      target_path = "/${file.key}"
      content     = file("${path.module}/files/netops-deploy/${file.key}")
      mode        = file.value
    }
  }
}

resource "incus_storage_volume" "netops_deploy_secrets" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "netops-deploy-secrets"
  project = local.project
  pool    = local.pool

  # OpenSSH rejects a private key without a final newline.
  file {
    target_path = "/ssh_key"
    content     = "${trimspace(var.netops_deploy_ssh_key)}\n"
    mode        = "0400"
  }

  file {
    target_path = "/github_token"
    content     = var.netops_deploy_github_token
    mode        = "0400"
  }

  file {
    target_path = "/ntfy_token"
    content     = var.ntfy_netops_token
    mode        = "0400"
  }
}

resource "incus_storage_volume" "netops_deploy_state" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "netops-deploy-state"
  project = local.project
  pool    = local.pool
}
