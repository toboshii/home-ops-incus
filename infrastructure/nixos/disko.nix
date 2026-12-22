# Boot disk (rpool) and tank only. ssdtank lives in disko-ssdtank.nix so installs never touch it.
{ lib, ... }:
let
  tank = [
    "ata-WDC_WD180EDGZ-11B2DA0_5GG0GS5M"
    "ata-WDC_WD180EDGZ-11CMXA0_PNG1UB5P"
    "ata-WDC_WD180EDGZ-11CMXA0_PNG1WSSP"
    "ata-WDC_WD180EDGZ-11CMXA0_PNG1XV2P"
  ];
in
{
  disko.devices = {
    disk = {
      boot = {
        type = "disk";
        device = "/dev/disk/by-id/nvme-CT500P3SSD8_2310E6B97DCC";
        content = {
          type = "gpt";
          partitions = {
            ESP = {
              size = "1G";
              type = "EF00";
              content = {
                type = "filesystem";
                format = "vfat";
                mountpoint = "/boot";
                mountOptions = [ "umask=0077" ];
              };
            };
            zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "rpool";
              };
            };
          };
        };
      };
    }
    // lib.listToAttrs (
      lib.imap0 (i: id: {
        name = "tank${toString i}";
        value = {
          type = "disk";
          device = "/dev/disk/by-id/${id}";
          content = {
            type = "gpt";
            partitions.zfs = {
              size = "100%";
              content = {
                type = "zfs";
                pool = "tank";
              };
            };
          };
        };
      }) tank
    );

    zpool.rpool = {
      type = "zpool";
      options.ashift = "12";
      rootFsOptions = {
        mountpoint = "none";
        atime = "off";
        compression = "lz4";
        xattr = "sa";
        acltype = "posixacl";
        dnodesize = "auto";
      };
      datasets = {
        root = {
          type = "zfs_fs";
          mountpoint = "/";
          options.mountpoint = "legacy";
        };
        nix = {
          type = "zfs_fs";
          mountpoint = "/nix";
          options.mountpoint = "legacy";
        };
        var = {
          type = "zfs_fs";
          mountpoint = "/var";
          options.mountpoint = "legacy";
        };
      };
    };

    zpool.tank = {
      type = "zpool";
      mode.topology = {
        type = "topology";
        vdev = [
          {
            mode = "mirror";
            members = [
              "tank0"
              "tank1"
            ];
          }
          {
            mode = "mirror";
            members = [
              "tank2"
              "tank3"
            ];
          }
        ];
      };
      options.ashift = "12";
      rootFsOptions = {
        mountpoint = "/tank";
        atime = "off";
        compression = "lz4";
        xattr = "sa";
        acltype = "posixacl";
        dnodesize = "auto";
      };
    };
  };
}
