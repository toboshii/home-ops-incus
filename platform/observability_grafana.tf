resource "incus_instance" "grafana" {
  running  = true
  type     = "container"
  name     = "grafana"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "docker:grafana/grafana:13.4.0@sha256:0dcf4655bb133fe9f477dadc16c89b28d3da234b4598221ea693c391ac0d68b2"

  # Disabled until the Hetzner Storage Box is set up:
  # "environment.HETZNER_STORAGE_METRICS_TOKEN" = var.hetzner_storage_metrics_token
  # SQLite and the local admin login until Postgres, Authentik and ntfy are restored:
  # "environment.NTFY_GRAFANA_TOKEN" = var.ntfy_grafana_token
  # "environment.GF_DATABASE_TYPE" = "postgres"
  # "environment.GF_DATABASE_HOST" = "postgres.homelab.internal:5432"
  # "environment.GF_DATABASE_NAME" = "grafana"
  # "environment.GF_DATABASE_USER" = "grafana"
  # "environment.GF_DATABASE_PASSWORD" = var.postgres_grafana_password
  # "environment.GF_AUTH_DISABLE_LOGIN_FORM" = "true"
  # "environment.GF_AUTH_OAUTH_AUTO_LOGIN" = "true"
  # "environment.GF_AUTH_GENERIC_OAUTH_ENABLED" = "true"
  # "environment.GF_AUTH_GENERIC_OAUTH_NAME" = "authentik"
  # "environment.GF_AUTH_GENERIC_OAUTH_CLIENT_ID" = var.grafana_client_id
  # "environment.GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET" = var.grafana_client_secret
  # "environment.GF_AUTH_GENERIC_OAUTH_AUTH_URL" = "https://authentik.${var.domain}/application/o/authorize/"
  # "environment.GF_AUTH_GENERIC_OAUTH_TOKEN_URL" = "https://authentik.${var.domain}/application/o/token/"
  # "environment.GF_AUTH_GENERIC_OAUTH_API_URL" = "https://authentik.${var.domain}/application/o/userinfo/"
  # "environment.GF_AUTH_GENERIC_OAUTH_SCOPES" = "openid profile email entitlements"
  # "environment.GF_AUTH_SIGNOUT_REDIRECT_URL" = "https://authentik.${var.domain}/application/o/grafana/end-session/"
  # "environment.GF_AUTH_GENERIC_OAUTH_USE_PKCE" = "true"
  # "environment.GF_AUTH_GENERIC_OAUTH_ROLE_ATTRIBUTE_PATH" = "contains(groups[*], 'grafana-admins') && 'GrafanaAdmin' || 'Viewer'"
  # "environment.GF_AUTH_GENERIC_OAUTH_ALLOW_ASSIGN_GRAFANA_ADMIN" = "true"
  config = {
    "limits.cpu"                                            = "2"
    "limits.memory"                                         = "1GiB"
    "environment.GF_PATHS_PROVISIONING"                     = "/etc/homelab/provisioning"
    "environment.GF_SERVER_ROOT_URL"                        = "https://grafana.${var.domain}"
    "environment.GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH" = "/etc/homelab/dashboards/infrastructure.json"
    "environment.GF_PLUGINS_PREINSTALL_SYNC"                = "yesoreyeram-infinity-datasource@4.1.6"
    "environment.GF_SECURITY_ADMIN_PASSWORD"                = var.grafana_admin_password
    "environment.GF_SMTP_ENABLED"                           = "false"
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

