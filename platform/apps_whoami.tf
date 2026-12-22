# Test endpoint for the ingress paths: whoami.<domain> (Cloudflare) and whoami-internal.<domain> (LAN/Tailscale).
resource "incus_instance" "whoami" {
  running  = true
  type     = "container"
  name     = "whoami"
  project  = local.project
  profiles = [incus_profile.homelab.name]
  image    = "docker:traefik/whoami:v1.12.0@sha256:c4717a8d1f0134a7444e24f881160e033991f23027c6c5a9a3f8fd22e70d1d44"

  config = {
    "limits.cpu"    = "1"
    "limits.memory" = "64MiB"
  }

  device {
    name       = "eth0"
    type       = "nic"
    properties = local.nics.whoami
  }
}
