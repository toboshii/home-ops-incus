{
  config,
  lib,
  pkgs,
  ...
}:
let
  address = "10.20.0.10";
  # Samba user names. Set passwords once on baka with `smbpasswd -a <user>`.
  shareUsers = [
    "toboshii"
    "starvoodew"
  ];
  # Files written over SMB belong to fifty6k, whichever user wrote them.
  share = path: {
    inherit path;
    "valid users" = "@fifty6k";
    "read only" = "no";
    "force user" = "fifty6k";
    "force group" = "fifty6k";
    "create mask" = "0664";
    "directory mask" = "2775";
  };
in
{
  imports = [
    ./alloy.nix
    ./backup.nix
    ./disko.nix
    ./hardware.nix
    ./homeops-deploy.nix
    ./storage.nix
  ];

  system.stateVersion = "26.11";
  nixpkgs.hostPlatform = "x86_64-linux";
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  time.timeZone = "UTC";

  boot.loader.systemd-boot.enable = true;
  # Every merge can add a system, and /boot is small.
  boot.loader.systemd-boot.configurationLimit = 20;
  boot.loader.efi.canTouchEfiVariables = true;

  networking = {
    hostName = "baka";
    useDHCP = false;
    useNetworkd = true;
    nftables.enable = true;
    firewall = {
      # DNS: CoreDNS on the host and Incus's dnsmasq on the instance bridge.
      allowedTCPPorts = [
        53
        8443
      ];
      allowedUDPPorts = [ 53 ];
      # DHCP from Incus's dnsmasq, and host exporters for Alloy.
      interfaces.homelab = {
        allowedUDPPorts = [ 67 ];
        allowedTCPPorts = [
          config.services.prometheus.exporters.node.port
          config.services.prometheus.exporters.smartctl.port
          config.services.prometheus.exporters.zfs.port
          config.services.prometheus.exporters.zfs-siebenmann.port
        ];
      };
    };
  };

  systemd.network = {
    netdevs."10-br0".netdevConfig = {
      Name = "br0";
      Kind = "bridge";
    };
    networks."10-uplink" = {
      matchConfig.Name = "en*";
      networkConfig.Bridge = "br0";
      linkConfig.RequiredForOnline = "enslaved";
    };
    # The uplink is a VLAN trunk: the Deco port carries VLAN 20 tagged and nothing untagged.
    netdevs."20-br0.20" = {
      netdevConfig = {
        Name = "br0.20";
        Kind = "vlan";
      };
      vlanConfig.Id = 20;
    };
    networks."20-br0" = {
      matchConfig.Name = "br0";
      vlan = [ "br0.20" ];
      networkConfig = {
        LinkLocalAddressing = "no";
        IPv6AcceptRA = false;
      };
      linkConfig.RequiredForOnline = "carrier";
    };
    networks."30-br0.20" = {
      matchConfig.Name = "br0.20";
      address = [ "${address}/24" ];
      gateway = [ "10.20.0.1" ];
      dns = [ "10.20.0.1" ];
      linkConfig.RequiredForOnline = "routable";
    };
  };

  environment.systemPackages = [ pkgs.disko ];
  programs.tmux = {
    enable = true;
    clock24 = true;
  };

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };

  # Tailscale split DNS sends only the homelab domain here, so every name resolves to Traefik.
  services.coredns = {
    enable = true;
    config = ''
      .:53 {
        bind ${address}
        template IN A {
          answer "{{ .Name }} 60 IN A ${address}"
        }
        template ANY ANY {
          rcode NOERROR
        }
      }
    '';
  };
  systemd.services.coredns = {
    wants = [ "network-online.target" ];
    after = [ "network-online.target" ];
  };

  services.tailscale = {
    enable = true;
    useRoutingFeatures = "server";
    # Written by `task infra:host:install`; only used for the first login.
    authKeyFile = "/var/lib/tailscale/auth-key";
    extraUpFlags = [
      "--advertise-routes=${address}/32"
      "--advertise-tags=tag:incus"
      "--accept-dns=false"
    ];
    # extraUpFlags only apply at login; this follows address changes.
    extraSetFlags = [ "--advertise-routes=${address}/32" ];
  };

  virtualisation.incus = {
    enable = true;
    package = pkgs.incus;
    ui.enable = true;
    preseed.config."core.https_address" = ":8443";
  };

  # Trusts INCUS_CLIENT_CERT's public half. The preseed fails when the certificate is already trusted.
  systemd.services.incus-admin-trust = lib.mkIf (builtins.pathExists ./incus-admin.crt) {
    wantedBy = [ "multi-user.target" ];
    after = [ "incus-preseed.service" ];
    requires = [ "incus.service" ];
    path = [
      config.virtualisation.incus.package
      pkgs.openssl
    ];
    serviceConfig.Type = "oneshot";
    script = ''
      fingerprint=$(openssl x509 -in ${./incus-admin.crt} -noout -fingerprint -sha256 | cut -d= -f2 | tr -d : | tr A-F a-f)
      incus config trust show "$fingerprint" >/dev/null 2>&1 ||
        incus config trust add-certificate --name administrator ${./incus-admin.crt}
    '';
  };

  # Gluetun cannot load modules from its container, and userspace WireGuard is slower.
  boot.kernelModules = [ "wireguard" ];

  # Owner of the NAS datasets; containers mounting them run as 5600:5600.
  users.groups.fifty6k.gid = 5600;
  users.users =
    lib.genAttrs shareUsers (_: {
      isNormalUser = true;
      extraGroups = [ "fifty6k" ];
    })
    // {
      fifty6k = {
        isSystemUser = true;
        uid = 5600;
        group = "fifty6k";
      };
      # Lets Incus map fifty6k into containers.
      root.subUidRanges = [
        {
          startUid = 5600;
          count = 1;
        }
      ];
      root.subGidRanges = [
        {
          startGid = 5600;
          count = 1;
        }
      ];
      root.openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDA501ed5o6VYVjeqq34UcCyBEa0MA/PHolhANFyzn0k"
      ];
    };

  # Scraped by Alloy over the instance bridge.
  services.prometheus.exporters = {
    node.enable = true;
    smartctl.enable = true;
    zfs.enable = true;
    # Scrubs and drive errors, which the zfs exporter lacks.
    zfs-siebenmann = {
      enable = true;
      depth = 2;
    };
  };

  services.samba = {
    enable = true;
    openFirewall = true;
    settings = {
      global = {
        "map to guest" = "never";
      };
      share = share "/tank/share";
      documents = share "/tank/documents";
    };
  };
}
