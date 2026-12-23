# Users, their passkeys and their group memberships are managed in Pocket ID.
resource "pocketid_group" "admins" {
  name          = "admins"
  friendly_name = "Admins"
}

# An empty allowed_user_groups lets every user in.
resource "pocketid_client" "grafana" {
  name                = "Grafana"
  client_id           = var.grafana_client_id
  client_secret       = var.grafana_client_secret
  callback_urls       = ["https://grafana.${var.domain}/login/generic_oauth"]
  launch_url          = "https://grafana.${var.domain}"
  allowed_user_groups = [pocketid_group.admins.id]
  skip_consent        = true
}

resource "pocketid_client" "tinyauth" {
  name                = "Tinyauth"
  client_id           = var.tinyauth_client_id
  client_secret       = var.tinyauth_client_secret
  callback_urls       = ["https://auth.${var.domain}/api/oauth/callback/pocketid"]
  allowed_user_groups = [pocketid_group.admins.id]
  skip_consent        = true
}
