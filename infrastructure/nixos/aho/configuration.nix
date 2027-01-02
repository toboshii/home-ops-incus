{
  config,
  modulesPath,
  ...
}:
{
  imports = [
    (modulesPath + "/installer/scan/not-detected.nix")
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
  boot.kernelParams = [ "panic=30" ];
  systemd.enableEmergencyMode = false;

  boot.supportedFilesystems = [ "zfs" ];
  boot.zfs.extraPools = [ "nvme" ];
  networking.hostId = "a7c0e5d2";

  networking = {
    hostName = "aho";
    useDHCP = false;
    useNetworkd = true;
    nftables.enable = true;
  };
  systemd.network.networks."10-uplink" = {
    matchConfig.PermanentMACAddress = "78:55:36:00:03:fb";
    networkConfig.DHCP = "ipv4";
  };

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
