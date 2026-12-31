resource "incus_instance" "tinyauth" {
  running  = true
  type     = "container"
  name     = "tinyauth"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "ghcr:tinyauthapp/tinyauth:v5.2.0@sha256:220aa235c76393a73fece831d7ba967b8698d3907fd8e3c4c952f699c7b142a5"

  # Every protected app needs its own CONFIG_DOMAIN and OAUTH_GROUPS; without them any signed-in user gets in.
  config = {
    "limits.cpu"                                                 = "1"
    "limits.memory"                                              = "128MiB"
    "environment.TINYAUTH_APPURL"                                = "https://auth.${var.domain}"
    "environment.TINYAUTH_LABELPROVIDER"                         = "none"
    "environment.TINYAUTH_ANALYTICS_ENABLED"                     = "false"
    "environment.TINYAUTH_AUTH_SECURECOOKIE"                     = "true"
    "environment.TINYAUTH_AUTH_TRUSTEDPROXIES"                   = local.addresses.traefik
    "environment.TINYAUTH_OAUTH_AUTOREDIRECT"                    = "pocketid"
    "environment.TINYAUTH_OAUTH_PROVIDERS_POCKETID_NAME"         = "Pocket ID"
    "environment.TINYAUTH_OAUTH_PROVIDERS_POCKETID_CLIENTID"     = var.tinyauth_client_id
    "environment.TINYAUTH_OAUTH_PROVIDERS_POCKETID_CLIENTSECRET" = var.tinyauth_client_secret
    "environment.TINYAUTH_OAUTH_PROVIDERS_POCKETID_AUTHURL"      = "https://id.${var.domain}/authorize"
    "environment.TINYAUTH_OAUTH_PROVIDERS_POCKETID_TOKENURL"     = "https://id.${var.domain}/api/oidc/token"
    "environment.TINYAUTH_OAUTH_PROVIDERS_POCKETID_USERINFOURL"  = "https://id.${var.domain}/api/oidc/userinfo"
    "environment.TINYAUTH_OAUTH_PROVIDERS_POCKETID_REDIRECTURL"  = "https://auth.${var.domain}/api/oauth/callback/pocketid"
    "environment.TINYAUTH_OAUTH_PROVIDERS_POCKETID_SCOPES"       = "openid,email,profile,groups"
    "environment.TINYAUTH_APPS_WHOAMI_CONFIG_DOMAIN"             = "whoami.${var.domain}"
    "environment.TINYAUTH_APPS_WHOAMI_OAUTH_GROUPS"              = "admins"
    "environment.TINYAUTH_APPS_QBITTORRENT_CONFIG_DOMAIN"        = "qbittorrent.${var.domain}"
    "environment.TINYAUTH_APPS_QBITTORRENT_OAUTH_GROUPS"         = "admins"
    "environment.TINYAUTH_APPS_RADARR_CONFIG_DOMAIN"             = "radarr.${var.domain}"
    "environment.TINYAUTH_APPS_RADARR_OAUTH_GROUPS"              = "admins"
    "environment.TINYAUTH_APPS_SONARR_CONFIG_DOMAIN"             = "sonarr.${var.domain}"
    "environment.TINYAUTH_APPS_SONARR_OAUTH_GROUPS"              = "admins"
    "environment.TINYAUTH_APPS_SONARRANIME_CONFIG_DOMAIN"        = "sonarr-anime.${var.domain}"
    "environment.TINYAUTH_APPS_SONARRANIME_OAUTH_GROUPS"         = "admins"
    "environment.TINYAUTH_APPS_PROWLARR_CONFIG_DOMAIN"           = "prowlarr.${var.domain}"
    "environment.TINYAUTH_APPS_PROWLARR_OAUTH_GROUPS"            = "admins"
    "environment.TINYAUTH_APPS_BAZARR_CONFIG_DOMAIN"             = "bazarr.${var.domain}"
    "environment.TINYAUTH_APPS_BAZARR_OAUTH_GROUPS"              = "admins"
    "environment.TINYAUTH_APPS_SABNZBD_CONFIG_DOMAIN"            = "sabnzbd.${var.domain}"
    "environment.TINYAUTH_APPS_SABNZBD_OAUTH_GROUPS"             = "admins"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.tinyauth
  }
}
