resource "incus_instance" "ntfy" {
  depends_on = [incus_instance.postgres]

  running  = true
  type     = "container"
  name     = "ntfy"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "docker:binwiederhier/ntfy:v2.40.0@sha256:d8d5029228fea8cbb61feb0b1e1cc83d4efbf883912adf2c89faeb76cc8ea757"

  # ntfy exits when PostgreSQL is not ready.
  config = {
    "boot.autostart"                              = "true"
    "boot.autorestart"                            = "true"
    "limits.cpu"                                  = "1"
    "limits.memory"                               = "256MiB"
    "oci.entrypoint"                              = "ntfy serve"
    "oci.uid"                                     = "1000"
    "oci.gid"                                     = "1000"
    "environment.NTFY_BASE_URL"                   = "https://ntfy.${var.domain}"
    "environment.NTFY_LISTEN_HTTP"                = ":8080"
    "environment.NTFY_AUTH_DEFAULT_ACCESS"        = "deny-all"
    "environment.NTFY_AUTH_ACCESS"                = "grafana:grafana:wo,netops:netops:wo,homeops:homeops:wo,reader:grafana:ro,reader:netops:ro,reader:homeops:ro"
    "environment.NTFY_ENABLE_LOGIN"               = "true"
    "environment.NTFY_REQUIRE_LOGIN"              = "true"
    "environment.NTFY_ENABLE_SIGNUP"              = "false"
    "environment.NTFY_ENABLE_RESERVATIONS"        = "false"
    "environment.NTFY_BEHIND_PROXY"               = "true"
    "environment.NTFY_CACHE_DURATION"             = "72h"
    "environment.NTFY_ATTACHMENT_CACHE_DIR"       = "/var/cache/ntfy/attachments"
    "environment.NTFY_ATTACHMENT_EXPIRY_DURATION" = "72h"
    "environment.NTFY_WEB_PUSH_EMAIL_ADDRESS"     = "homelab@${var.domain}"
    "environment.NTFY_DATABASE_URL"               = var.ntfy_database_url
    "environment.NTFY_AUTH_USERS"                 = "reader:${var.ntfy_reader_hash}:user,grafana:${var.ntfy_grafana_hash}:user,netops:${var.ntfy_netops_hash}:user,homeops:${var.ntfy_homeops_hash}:user"
    "environment.NTFY_AUTH_TOKENS"                = "grafana:${var.ntfy_grafana_token},netops:${var.ntfy_netops_token},homeops:${var.ntfy_homeops_token}"
    "environment.NTFY_WEB_PUSH_PUBLIC_KEY"        = yamldecode(var.ntfy_web_push_keys)["web-push-public-key"]
    "environment.NTFY_WEB_PUSH_PRIVATE_KEY"       = yamldecode(var.ntfy_web_push_keys)["web-push-private-key"]
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.ntfy
  }

  device {
    name = "cache"
    type = "disk"
    properties = {
      pool   = local.pool
      source = incus_storage_volume.ntfy.name
      path   = "/var/cache/ntfy"
    }
  }
}

# Attachments, which expire after 72 hours. Messages are in PostgreSQL.
resource "incus_storage_volume" "ntfy" {
  lifecycle {
    prevent_destroy = true
  }

  name    = "ntfy"
  project = local.project
  pool    = local.pool

  config = {
    "initial.uid" = "1000"
    "initial.gid" = "1000"
  }
}
