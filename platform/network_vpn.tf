# The vpn network has no host address, so its only way out is the gluetun instance.
locals {
  vpn_nics = {
    # Forwards packets from internet addresses, so IPv4 filtering and ACLs cannot apply.
    gluetun = {
      network                   = "vpn"
      name                      = "eth1"
      "ipv4.address"            = "10.101.0.4/24"
      "ipv6.address"            = "none"
      "security.mac_filtering"  = "true"
      "security.ipv6_filtering" = "true"
    }
    qbittorrent = {
      network                                = "vpn"
      name                                   = "eth0"
      "ipv4.address"                         = "10.101.0.3/24"
      "ipv4.gateway"                         = "10.101.0.4"
      "ipv6.address"                         = "none"
      "security.ipv4_filtering"              = "true"
      "security.ipv6_filtering"              = "true"
      "security.acls"                        = incus_network_acl.qbittorrent.name
      "security.acls.default.ingress.action" = "drop"
      "security.acls.default.egress.action"  = "drop"
    }
  }
}

resource "incus_network_acl" "qbittorrent" {
  project = "default"
  name    = "vpn-qbittorrent"

  ingress = concat(
    [
      for source in [
        local.addresses.traefik,
        local.addresses.radarr,
        local.addresses.sonarr,
        local.addresses["sonarr-anime"],
        ] : {
        action           = "allow"
        state            = "enabled"
        source           = source
        protocol         = "tcp"
        destination_port = "8080"
      }
    ],
    # Peers, through the port forwarded by AirVPN.
    [
      for protocol in ["tcp", "udp"] : {
        action           = "allow"
        state            = "enabled"
        source           = local.internet
        protocol         = protocol
        destination_port = var.airvpn_forwarded_port
      }
    ],
  )

  egress = [
    for protocol in ["tcp", "udp", "icmp4"] : {
      action      = "allow"
      state       = "enabled"
      destination = local.internet
      protocol    = protocol
    }
  ]
}
