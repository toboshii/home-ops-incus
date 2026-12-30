# Incus managed bridges live in default; project-owned networks require OVN.
resource "incus_network" "homelab" {
  name    = "homelab"
  project = "default"
  type    = "bridge"

  config = {
    "ipv4.address" = "10.100.0.1/24"
    "ipv4.nat"     = "true"
    "ipv6.address" = "none"
    "dns.domain"   = "homelab.internal"
    "dns.mode"     = "managed"
    "raw.dnsmasq"  = "address=/id.${var.domain}/10.100.0.12" # Might need to review this: https://linuxcontainers.org/incus/docs/main/reference/network_bridge/#network_bridge-common:raw.dnsmasq
  }
}

# No host address: baka cannot route, NAT or resolve names for this network.
resource "incus_network" "vpn" {
  name    = "vpn"
  project = "default"
  type    = "bridge"

  config = {
    "ipv4.address" = "none"
    "ipv6.address" = "none"
    # The MTU of the tunnel.
    "bridge.mtu" = "1280"
  }
}
