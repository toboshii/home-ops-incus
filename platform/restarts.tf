# Incus applies configuration changes to a running container, but most applications only read them when they start.
locals {
  # netops-deploy is not listed: a restart kills a running deploy. Restart it manually between deploys.
  restart_instances = [
    incus_instance.alloy,
    incus_instance.bazarr,
    incus_instance.cloudflared,
    incus_instance.gluetun,
    incus_instance.grafana,
    incus_instance.jellyfin,
    incus_instance.loki,
    incus_instance.ntfy,
    incus_instance.pocket_id,
    incus_instance.postgres,
    incus_instance.postgres_exporter,
    incus_instance.prowlarr,
    incus_instance.qbittorrent,
    incus_instance.radarr,
    incus_instance.recyclarr,
    incus_instance.sabnzbd,
    incus_instance.seerr,
    incus_instance.silo,
    incus_instance.sonarr,
    incus_instance.sonarr_anime,
    incus_instance.tinyauth,
    incus_instance.traefik,
    incus_instance.valkey,
    incus_instance.valkey_exporter,
    incus_instance.victoriametrics,
    incus_instance.whoami,
  ]

  restart_files = {
    alloy     = setunion(incus_storage_volume.alloy_config.file, incus_storage_volume.alloy_secrets.file)
    gluetun   = incus_storage_volume.gluetun_config.file
    grafana   = incus_storage_volume.grafana_config.file
    loki      = incus_storage_volume.loki_config.file
    postgres  = incus_storage_volume.postgres_config.file
    recyclarr = incus_storage_volume.recyclarr_config.file
    traefik   = incus_storage_volume.traefik_config.file
  }

  # Path prefixes of files that take effect without a restart.
  restart_exceptions = {
    alloy    = ["/blackbox.yml"]
    grafana  = ["/dashboards/"]
    postgres = ["/initdb/", "/postgres-reconcile.sh"]
    traefik  = ["/routes.yml"]
  }

  restart_triggers = {
    for instance in local.restart_instances :
    instance.name => sha256(jsonencode([
      # platform:pgsql:reconcile applies the POSTGRES_ passwords without a restart.
      { for key, value in instance.config : key => value if can(regex("^(environment|oci)\\.", key)) && !startswith(key, "environment.POSTGRES_") },
      [
        for file in lookup(local.restart_files, instance.name, []) : [file.target_path, file.content]
        if !anytrue([for prefix in lookup(local.restart_exceptions, instance.name, []) : startswith(file.target_path, prefix)])
      ],
    ]))
  }
}

# A failed restart taints its resource, so the next apply tries again.
resource "terraform_data" "restart_postgres" {
  triggers_replace = local.restart_triggers.postgres

  provisioner "local-exec" {
    command = "../operations/scripts/restart-instance.sh postgres ${plantimestamp()}"
  }
}

resource "terraform_data" "restart" {
  # ntfy exits when PostgreSQL is not ready.
  depends_on = [terraform_data.restart_postgres]
  for_each   = { for name, trigger in local.restart_triggers : name => trigger if name != "postgres" }

  triggers_replace = each.value

  provisioner "local-exec" {
    command = "../operations/scripts/restart-instance.sh ${each.key} ${plantimestamp()}"
  }
}
