{
  config,
  modulesPath,
  ...
}:
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
    ./backup.nix
    ./disko.nix
  ];

  system.stateVersion = "26.11";
  nixpkgs.hostPlatform = "x86_64-linux";
  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  time.timeZone = "UTC";

  hardware.cpu.intel.updateMicrocode = config.hardware.enableRedistributableFirmware;
  boot.initrd.availableKernelModules = [
    "nvme"
    "xhci_pci"
    "usbhid"
    "usb_storage"
    "uas"
    "sd_mod"
  ];
  boot.kernelModules = [ "kvm-intel" ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.systemd-boot.configurationLimit = 20;
  boot.loader.efi.canTouchEfiVariables = true;

  # Nobody is at the console: restart after a panic, and keep booting to SSH when a unit fails.
  boot.kernelParams = [
    "panic=30"
    # Without UAS: with it, the TerraMaster enclosure resets its drives under read load.
    "usb-storage.quirks=174c:235c:u"
  ];
  systemd.enableEmergencyMode = false;

  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.extraPools = [
    "backup"
    "nvme"
  ];
  services.zfs.autoScrub.enable = true;
  networking.hostId = "a7c0e5d2";

  networking = {
    hostName = "aho";
    useDHCP = false;
    useNetworkd = true;
    nftables.enable = true;
  };

  # The Deco port carries VLAN 20 tagged. Untagged DHCP is the fallback if the Deco loses that setup.
  systemd.network = {
    # Only one of the two networks works at a time.
    wait-online.anyInterface = true;
    netdevs."20-vlan20" = {
      netdevConfig = {
        Name = "vlan20";
        Kind = "vlan";
      };
      vlanConfig.Id = 20;
    };
    networks."10-uplink" = {
      # The VLAN has the same MAC address.
      matchConfig = {
        PermanentMACAddress = "78:55:36:00:03:fb";
        Type = "ether";
      };
      vlan = [ "vlan20" ];
      networkConfig.DHCP = "ipv4";
    };
    networks."20-vlan20" = {
      matchConfig.Name = "vlan20";
      address = [ "10.20.0.11/24" ];
      dns = [ "10.20.0.1" ];
      # DHCP routes have metric 1024 and win while the port is untagged.
      routes = [
        {
          Gateway = "10.20.0.1";
          Metric = 2048;
        }
      ];
    };
  };

  # Log in once with `tailscale up --advertise-tags=tag:incus --accept-dns=false`.
  services.tailscale.enable = true;

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "prohibit-password";
    };
  };
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDA501ed5o6VYVjeqq34UcCyBEa0MA/PHolhANFyzn0k"
  ];
}
