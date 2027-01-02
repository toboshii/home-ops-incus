# Boot disk only. The system is on ext4, so a ZFS problem cannot stop aho from booting.
{
  disko.devices = {
    disk.boot = {
      type = "disk";
      device = "/dev/disk/by-id/nvme-ORICO_HNIIUMH5GA5VLBJ7B2NK";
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
          root = {
            size = "100G";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
            };
          };
          zfs = {
            size = "100%";
            content = {
              type = "zfs";
              pool = "nvme";
            };
          };
        };
      };
    };

    zpool.nvme = {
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
    };
  };
}
