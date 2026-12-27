resource "incus_instance" "grafana" {
  running  = true
  type     = "container"
  name     = "grafana"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "docker:grafana/grafana:13.4.1@sha256:5733544633c2af3000acf7cb689848aaa9a87f8562d15e3f27b3f0f1341263a7"

  # Disabled until the Hetzner Storage Box is set up:
  # "environment.HETZNER_STORAGE_METRICS_TOKEN" = var.hetzner_storage_metrics_token
  # SQLite until Grafana moves to Postgres:
  # "environment.GF_DATABASE_TYPE" = "postgres"
  # "environment.GF_DATABASE_HOST" = "postgres.homelab.internal:5432"
  # "environment.GF_DATABASE_NAME" = "grafana"
  # "environment.GF_DATABASE_USER" = "grafana"
  # "environment.GF_DATABASE_PASSWORD" = var.postgres_grafana_password
  config = {
    "limits.cpu"                                                   = "2"
    "limits.memory"                                                = "1GiB"
    "environment.GF_PATHS_PROVISIONING"                            = "/etc/homelab/provisioning"
    "environment.GF_SERVER_ROOT_URL"                               = "https://grafana.${var.domain}"
    "environment.GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH"        = "/etc/homelab/dashboards/infrastructure.json"
    "environment.GF_PLUGINS_PREINSTALL_SYNC"                       = "yesoreyeram-infinity-datasource@4.1.6"
    "environment.GF_SECURITY_ADMIN_PASSWORD"                       = var.grafana_admin_password
    "environment.GF_SMTP_ENABLED"                                  = "false"
    "environment.NTFY_GRAFANA_TOKEN"                               = var.ntfy_grafana_token
    "environment.GF_AUTH_GENERIC_OAUTH_ENABLED"                    = "true"
    "environment.GF_AUTH_GENERIC_OAUTH_NAME"                       = "Pocket ID"
    "environment.GF_AUTH_GENERIC_OAUTH_CLIENT_ID"                  = var.grafana_client_id
    "environment.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET"              = var.grafana_client_secret
    "environment.GF_AUTH_GENERIC_OAUTH_AUTH_URL"                   = "https://id.${var.domain}/authorize"
    "environment.GF_AUTH_GENERIC_OAUTH_TOKEN_URL"                  = "https://id.${var.domain}/api/oidc/token"
    "environment.GF_AUTH_GENERIC_OAUTH_API_URL"                    = "https://id.${var.domain}/api/oidc/userinfo"
    "environment.GF_AUTH_GENERIC_OAUTH_SCOPES"                     = "openid profile email groups"
    "environment.GF_AUTH_GENERIC_OAUTH_USE_PKCE"                   = "true"
    "environment.GF_AUTH_GENERIC_OAUTH_ROLE_ATTRIBUTE_PATH"        = "contains(groups[*], 'admins') && 'GrafanaAdmin' || 'Viewer'"
    "environment.GF_AUTH_GENERIC_OAUTH_ALLOW_ASSIGN_GRAFANA_ADMIN" = "true"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.grafana
  }

  device {
    name = "data"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.grafana.name
      path   = "/var/lib/grafana"
    }
  }

  device {
    name = "config"
    type = "disk"
    properties = {
      pool     = local.pool
      source   = incus_storage_volume.grafana_config.name
      path     = "/etc/homelab"
      readonly = "true"
    }
  }

}

resource "incus_storage_volume" "grafana" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "grafana"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid"        = "472"
    "initial.gid"        = "472"
    "snapshots.schedule" = "@hourly"
    "snapshots.expiry"   = "7d"
  }

}

resource "incus_storage_volume" "grafana_config" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "grafana-config"
  project = local.project
  pool    = local.pool

  dynamic "file" {
    for_each = fileset("${path.module}/files/grafana", "{dashboards/*,provisioning/datasources/*,provisioning/dashboards/*,provisioning/alerting/*}")
    content {
      target_path = "/${file.value}"
      content = replace(
        replace(
          replace(
            replace(file("${path.module}/files/grafana/${file.value}"), "/etc/grafana/dashboards", "/etc/homelab/dashboards"),
            "example.com", var.domain
          ),
          "http://loki:3100", "http://loki.homelab.internal:3100"
        ),
        "http://victoriametrics:8428", "http://victoriametrics.homelab.internal:8428"
      )
      mode               = "0644"
      create_directories = true
    }
  }
}

